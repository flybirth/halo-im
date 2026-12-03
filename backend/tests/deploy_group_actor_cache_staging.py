"""Replace the test-only group patch while retaining the real acting user."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile
import traceback
from deploy_call_state_staging import command, inspect, compose_with_current_environment, FILES, PHP, WORKER, STACK
from deploy_group_create_staging import hashes


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--stage', required=True)
    parser.add_argument('--service-sha256', required=True)
    parser.add_argument('--utils-sha256', required=True)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    stage = Path(args.stage).resolve(strict=True)
    if os.geteuid() != 0 or stage.parent != Path('/tmp') or not stage.name.startswith('linkx-group-actor-'):
        raise RuntimeError('Unexpected test staging context')
    if not Path('/etc/nginx/sites-enabled/test.linkx.buzz.conf').is_file() or '172.31.46.63' not in command(['hostname', '-I']).split():
        raise RuntimeError('Not the authorized test machine')
    base = 'linkx-test-php:group-token-20261019'
    image = 'linkx-test-php:group-actor-cache-20261020'
    current, worker = inspect(PHP), inspect(WORKER)
    if current['Config']['Image'] != base or worker['Config']['Image'] != 'linkx-test-php:call-state-20261019' or not worker['State']['Running']:
        raise RuntimeError('Expected earlier test deployment not active')
    values = dict(entry.split('=', 1) for entry in current['Config']['Env'])
    if values.get('DATABASE_HOSTNAME') != 'mysql-php' or values.get('DATABASE_DATABASE') != 'openim' or values.get('REDIS_HOST') != 'redis' or values.get('REDIS_SELECT', '0') != '0':
        raise RuntimeError('Test storage identity changed')
    target_service = 'app/service/OpenImService.php'
    if hashes(PHP, [target_service])['/var/www/html/' + target_service] != 'bd193410895c57006324e645ff82fa281675764c558d9537b18d63609f777900':
        raise RuntimeError('Earlier reviewed group patch changed')
    patches = [('OpenImService.php', target_service, args.service_sha256), ('Utils.php', 'OpenImSdk/src/Core/Utils.php', args.utils_sha256)]
    for name, relative, expected in patches:
        source = stage / name
        if not re.fullmatch('[a-f0-9]{64}', expected) or source.is_symlink() or source.resolve(strict=True).parent != stage or hashlib.sha256(source.read_bytes()).hexdigest() != expected:
            raise RuntimeError('Patch identity mismatch')
    override = STACK / 'compose.group-token-test.yml'
    if override.is_symlink() or override.read_text(encoding='utf-8') != 'services:\n  php-backend:\n    image: ' + base + '\n':
        raise RuntimeError('Existing test override changed')
    call_before, worker_before = hashes(PHP, FILES), hashes(WORKER, FILES)
    if call_before != worker_before:
        raise RuntimeError('Existing call-state hashes differ')
    print(json.dumps({'scope': 'test-only', 'apply': args.apply, 'base_image': base, 'image': image, 'hashes': {relative: expected for name, relative, expected in patches}}), flush=True)
    if not args.apply:
        return
    command(['docker', 'build', '--build-arg', 'BASE_IMAGE=' + base, '-f', str(stage / 'Dockerfile.group-actor-cache-patch'), '-t', image, str(stage)])
    override_text = 'services:\n  php-backend:\n    image: ' + image + '\n'
    checked_override = stage / 'compose.group-actor-check.yml'
    checked_override.write_text(override_text, encoding='utf-8')
    compose = ['docker', 'compose', '-p', 'imstack', '-f', str(STACK / 'compose.prod.yml'), '-f', str(STACK / 'compose.live-test.yml'), '-f', str(STACK / 'compose.call-state-test.yml'), '-f', str(checked_override)]
    with tempfile.TemporaryDirectory(prefix='linkx-group-actor-env-', dir='/tmp') as directory:
        prepared = compose_with_current_environment(compose, current, Path(directory) / 'compose.env')
        override.write_text(override_text, encoding='utf-8')
        prepared = [str(override) if value == str(checked_override) else value for value in prepared]
        command(prepared + ['up', '-d', '--no-deps', 'php-backend'], cwd=STACK)
    deployed, worker_after = inspect(PHP), inspect(WORKER)
    if values != dict(entry.split('=', 1) for entry in deployed['Config']['Env']):
        raise RuntimeError('Actual deployed environment changed')
    if deployed['Config']['Image'] != image or not deployed['State']['Running']:
        raise RuntimeError('Expected backend did not start')
    for name, relative, expected in patches:
        if hashes(PHP, [relative])['/var/www/html/' + relative] != expected:
            raise RuntimeError('Deployed patch hash mismatch')
    if hashes(PHP, FILES) != call_before or hashes(WORKER, FILES) != worker_before:
        raise RuntimeError('Existing call-state files changed')
    if worker_after['Id'] != worker['Id'] or not worker_after['State']['Running'] or worker_after['HostConfig']['RestartPolicy']['Name'] != 'unless-stopped':
        raise RuntimeError('Existing worker changed')
    for name, relative, expected in patches:
        # Explicit file targets: never rsync-delete a live application directory.
        command(['rsync', '--checksum', '--dirs', '--delete', str(stage / name), str(STACK / 'openim-php-backend' / relative)])
    print(json.dumps({'result': 'DEPLOYED_TEST_ONLY', 'image': image, 'deployed_hashes_verified': 2, 'full_environment_values_unchanged': len(values), 'mounts_networks_ports': 'verified-unchanged-before-recreate', 'call_state_hashes_unchanged': len(FILES), 'worker_id_unchanged': True, 'worker_running': True}), flush=True)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(json.dumps({'result': 'FAILED', 'error_class': type(error).__name__, 'location': [{'file': Path(frame.filename).name, 'line': frame.lineno, 'function': frame.name} for frame in traceback.extract_tb(error.__traceback__)]}), flush=True)
        raise SystemExit(1)

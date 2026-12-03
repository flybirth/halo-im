"""Only correct the authorized test PHP backend's public push gateway host.

No account login, credential output, database write, image build or production
target is supported. Reuses the existing verified Compose/environment workflow.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile
import traceback

from deploy_call_state_staging import command, inspect, compose_with_current_environment, PHP, STACK


def environment(item):
    return dict(entry.split('=', 1) for entry in item['Config']['Env'])


def topology(item):
    return (
        sorted((m['Type'], m['Source'], m['Destination'], m['RW']) for m in item['Mounts']),
        sorted(item['NetworkSettings']['Networks']),
        item['HostConfig'].get('PortBindings'),
        item['HostConfig'].get('RestartPolicy'),
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--stage', required=True)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    stage = Path(args.stage).resolve(strict=True)
    if os.geteuid() != 0 or stage.parent != Path('/tmp') or not stage.name.startswith('linkx-push-host-'):
        raise RuntimeError('Unexpected staging context')
    if not Path('/etc/nginx/sites-enabled/test.linkx.buzz.conf').is_file() or '172.31.46.63' not in command(['hostname', '-I']).split():
        raise RuntimeError('Not the authorized test machine')
    current = inspect(PHP)
    expected_files = [str(STACK / name) for name in (
        'compose.prod.yml', 'compose.live-test.yml', 'compose.call-state-test.yml', 'compose.group-token-test.yml',
    )]
    labels = current['Config']['Labels']
    if labels.get('com.docker.compose.project.config_files', '').split(',') != expected_files or labels.get('com.docker.compose.project.working_dir') != str(STACK):
        raise RuntimeError('Unexpected existing Compose configuration')
    if current['Config']['Image'] != 'linkx-test-php:group-actor-cache-20261020' or not current['State']['Running']:
        raise RuntimeError('Expected test backend is not running')
    old = environment(current)
    if old.get('ANDROID_PUSH_WS_URL') != 'wss://app.linkx.buzz/android-push/ws' or old.get('DATABASE_HOSTNAME') != 'mysql-php' or old.get('DATABASE_DATABASE') != 'openim':
        raise RuntimeError('Expected test environment mismatch')
    new = {**old, 'ANDROID_PUSH_WS_URL': 'wss://test.linkx.buzz/android-push/ws'}
    source = stage / 'compose.android-push-test.yml'
    target = STACK / source.name
    expected_source = 'services:\n  php-backend:\n    environment:\n      ANDROID_PUSH_WS_URL: wss://test.linkx.buzz/android-push/ws\n'
    if source.is_symlink() or source.read_text(encoding='utf-8') != expected_source or target.exists():
        raise RuntimeError('Unexpected or already-installed override')
    names = command(['docker', 'ps', '--format', '{{.Names}}']).splitlines()
    other_ids = {name: inspect(name)['Id'] for name in names if name != PHP}
    compose = ['docker', 'compose', '-p', 'imstack']
    for path in expected_files:
        compose += ['-f', path]
    with tempfile.TemporaryDirectory(prefix='linkx-push-host-env-', dir='/tmp') as env_dir:
        prepared = compose_with_current_environment(compose, current, Path(env_dir) / 'compose.env')
        checked = prepared + ['-f', str(source)]
        rendered = json.loads(command(checked + ['config', '--format', 'json'], cwd=STACK))['services']['php-backend']
        image = json.loads(command(['docker', 'image', 'inspect', current['Config']['Image']]))[0]
        predicted = dict(entry.split('=', 1) for entry in image['Config'].get('Env', []))
        predicted.update({key: str(value or '') for key, value in rendered.get('environment', {}).items()})
        if predicted != new or rendered['image'] != current['Config']['Image']:
            raise RuntimeError('Candidate changes more than the approved gateway environment')
        print(json.dumps({'result': 'PRECHECK_PASSED', 'apply': args.apply, 'scope': 'test-php-backend-only',
                          'changedEnvironmentKeys': ['ANDROID_PUSH_WS_URL'], 'unchangedEnvironmentCount': len(old)-1,
                          'overrideSha256': hashlib.sha256(source.read_bytes()).hexdigest(), 'otherContainers': len(other_ids)}), flush=True)
        if not args.apply:
            return
        command(['rsync', '--checksum', '--dirs', '--delete', str(source), str(target)])
        if target.read_bytes() != source.read_bytes():
            raise RuntimeError('Persisted override does not match reviewed source')
        command(prepared + ['-f', str(target), 'up', '-d', '--no-deps', 'php-backend'], cwd=STACK)
    deployed = inspect(PHP)
    if environment(deployed) != new or deployed['Config']['Image'] != current['Config']['Image'] or not deployed['State']['Running'] or topology(deployed) != topology(current):
        raise RuntimeError('Post-deployment runtime mismatch')
    if any(inspect(name)['Id'] != identity or not inspect(name)['State']['Running'] for name, identity in other_ids.items()):
        raise RuntimeError('Unrelated service changed')
    print(json.dumps({'result': 'APPLIED_TEST_ONLY', 'backendRecreated': deployed['Id'] != current['Id'],
                      'imageUnchanged': True, 'changedEnvironmentKeys': ['ANDROID_PUSH_WS_URL'],
                      'unchangedEnvironmentCount': len(old)-1, 'topologyUnchanged': True,
                      'otherContainerIdsUnchanged': len(other_ids), 'backendRunning': True,
                      'persistentOverride': str(target), 'temporaryEnvironmentRemoved': True}), flush=True)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(json.dumps({'result': 'FAILED', 'errorClass': type(error).__name__,
                          'locations': [{'file': Path(frame.filename).name, 'line': frame.lineno} for frame in traceback.extract_tb(error.__traceback__)]}), flush=True)
        raise SystemExit(1)

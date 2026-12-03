"""Single-file test-only patch; never emits current environment values."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import traceback
from deploy_call_state_staging import command, inspect, compose_with_current_environment, FILES, PHP, WORKER, STACK


def hashes(container, paths):
    output = command(["docker", "exec", container, "sha256sum"] + ["/var/www/html/" + path for path in paths])
    return {line.split(None, 1)[1]: line.split(None, 1)[0] for line in output.splitlines()}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", required=True)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    stage = Path(args.stage).resolve(strict=True)
    if os.geteuid() != 0 or stage.parent != Path("/tmp") or not stage.name.startswith("linkx-group-token-"):
        raise RuntimeError("Unexpected test staging context")
    if not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file() or "172.31.46.63" not in command(["hostname", "-I"]).split():
        raise RuntimeError("Not the authorized test machine")
    current = inspect(PHP)
    worker = inspect(WORKER)
    base = "linkx-test-php:call-state-20261019"
    image = "linkx-test-php:group-token-20261019"
    if current["Config"]["Image"] != base or worker["Config"]["Image"] != base or not worker["State"]["Running"]:
        raise RuntimeError("Expected call-state deployment not active")
    values = dict(entry.split("=", 1) for entry in current["Config"]["Env"])
    if values.get("DATABASE_HOSTNAME") != "mysql-php" or values.get("DATABASE_DATABASE") != "openim" or values.get("REDIS_HOST") != "redis" or values.get("REDIS_SELECT", "0") != "0":
        raise RuntimeError("Test storage identity changed")
    source = stage / "OpenImService.php"
    if source.is_symlink() or source.resolve().parent != stage:
        raise RuntimeError("Unexpected patch source")
    expected = hashlib.sha256(source.read_bytes()).hexdigest()
    if expected != "bd193410895c57006324e645ff82fa281675764c558d9537b18d63609f777900":
        raise RuntimeError("Patch does not match the verified source")
    if not (stage / "Dockerfile.group-token-patch").is_file():
        raise RuntimeError("Patch Dockerfile missing")
    call_before = hashes(PHP, FILES)
    worker_before = hashes(WORKER, FILES)
    if call_before != worker_before:
        raise RuntimeError("Existing call-state hashes differ")
    override = STACK / "compose.group-token-test.yml"
    if override.exists():
        raise RuntimeError("Single-file patch already staged; review before replacement")
    print(json.dumps({"scope": "test-only", "apply": args.apply, "base_image": base, "image": image, "source_sha256": expected, "worker": "preserve-existing-container"}), flush=True)
    if not args.apply:
        return
    command(["docker", "build", "--build-arg", "BASE_IMAGE=" + base, "-f", str(stage / "Dockerfile.group-token-patch"), "-t", image, str(stage)])
    override.write_text("services:\n  php-backend:\n    image: " + image + "\n", encoding="utf-8")
    compose = ["docker", "compose", "-p", "imstack", "-f", str(STACK / "compose.prod.yml"), "-f", str(STACK / "compose.live-test.yml"), "-f", str(STACK / "compose.call-state-test.yml"), "-f", str(override)]
    with tempfile.TemporaryDirectory(prefix="linkx-group-compose-env-", dir="/tmp") as directory:
        prepared = compose_with_current_environment(compose, current, Path(directory) / "compose.env")
        command(prepared + ["up", "-d", "--no-deps", "php-backend"], cwd=STACK)
    deployed = inspect(PHP)
    after_values = dict(entry.split("=", 1) for entry in deployed["Config"]["Env"])
    if values != after_values:
        print(json.dumps({"changed_environment_keys": sorted(key for key in values.keys() | after_values.keys() if values.get(key) != after_values.get(key))}), flush=True)
        raise RuntimeError("Actual deployed environment changed")
    target = "app/service/OpenImService.php"
    if hashes(PHP, [target]).get("/var/www/html/" + target) != expected:
        raise RuntimeError("Deployed source hash mismatch")
    if hashes(PHP, FILES) != call_before or hashes(WORKER, FILES) != worker_before:
        raise RuntimeError("Existing call-state code changed")
    worker_after = inspect(WORKER)
    if worker_after["Id"] != worker["Id"] or not worker_after["State"]["Running"] or worker_after["HostConfig"]["RestartPolicy"]["Name"] != "unless-stopped":
        raise RuntimeError("Existing call worker changed")
    if deployed["Config"]["Image"] != image or not deployed["State"]["Running"]:
        raise RuntimeError("Expected backend did not start")
    shutil.copy2(source, STACK / "openim-php-backend" / target)
    print(json.dumps({"result": "DEPLOYED_TEST_ONLY", "image": image, "source_sha256": expected, "full_environment_values_unchanged": len(values), "mounts_networks_ports": "verified-unchanged-before-recreate", "call_state_hashes_unchanged": len(FILES), "worker_container_id_unchanged": True, "worker_running": True, "worker_restart_policy": "unless-stopped"}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(json.dumps({"result": "FAILED", "error_class": type(error).__name__, "location": [{"file": Path(frame.filename).name, "line": frame.lineno, "function": frame.name} for frame in traceback.extract_tb(error.__traceback__)]}), flush=True)
        raise SystemExit(1)

"""Scoped test-host patch deployment. Never prints environment/credentials.

Run via sudo on the verified test host, from an explicitly supplied /tmp stage.
Only --apply mutates the existing service. No production host is accepted.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
import traceback


FILES = (
    "app/controller/CallController.php",
    "app/service/CallStateService.php",
    "app/command/ExpireCalls.php",
    "config/console.php",
    "docker/call-expiry-scheduler.sh",
)
PHP = "imstack-php-backend-1"
WORKER = "imstack-call-expiry-scheduler-test"
STACK = Path("/opt/openim-stack")


def command(args, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=True, **kwargs).stdout.strip()


def inspect(name):
    return json.loads(command(["docker", "inspect", name]))[0]


def environment_dict(value):
    if isinstance(value, dict):
        return value
    return dict(item.split("=", 1) if "=" in item else (item, None) for item in value or [])


def compose_with_current_environment(compose, current, env_path):
    # Recover interpolation only from the currently deployed test project. Never
    # echo values or read a different project's credentials.
    raw = json.loads(command(compose + ["config", "--no-interpolate", "--format", "json"], cwd=STACK))
    names = command(["docker", "ps", "-a", "--filter", "label=com.docker.compose.project=imstack", "--format", "{{.Names}}"])
    snapshots = {}
    by_name = {}
    mongo_bootstrap = ""
    for name in names.splitlines():
        item = inspect(name)
        service = item["Config"]["Labels"].get("com.docker.compose.service")
        values = dict(entry.split("=", 1) for entry in item["Config"].get("Env", []))
        if service:
            snapshots[service] = values
        if service == "mongo":
            mongo_bootstrap = " ".join(item["Config"].get("Cmd") or [])
        for key, value in values.items():
            by_name.setdefault(key, set()).add(value)
    recovered = {}
    for service, config in raw.get("services", {}).items():
        values = snapshots.get(service, {})
        for key, expression in environment_dict(config.get("environment")).items():
            match = re.fullmatch(r"\$\{([A-Z_][A-Z_0-9]*)(?::[-?][^}]*)?\}", str(expression))
            if match and key in values:
                variable = match[1]
                if variable in recovered and recovered[variable] != values[key]:
                    raise RuntimeError("Conflicting current interpolation variable: " + variable)
                recovered[variable] = values[key]
    variables = set(re.findall(r"\$\{([A-Z_][A-Z_0-9]*)", json.dumps(raw)))
    for key in variables - recovered.keys():
        candidates = by_name.get(key, set())
        if len(candidates) == 1:
            recovered[key] = next(iter(candidates))
    if "MONGO_APP_PASSWORD" in variables and "MONGO_APP_PASSWORD" not in recovered:
        # This test stack originally embedded its exact app-user bootstrap in
        # mongo's command instead of Environment. Match that explicit user only;
        # do not guess a default password or change the database container.
        match = re.search(r'user:\s*\\?"openIM\\?"\s*,\s*pwd:\s*\\?"([^"\\]+)\\?"', mongo_bootstrap)
        if "openim_v3" in mongo_bootstrap and match:
            recovered["MONGO_APP_PASSWORD"] = match[1]
    required = set(re.findall(r"\$\{([A-Z_][A-Z_0-9]*):\?", json.dumps(raw)))
    missing = sorted(required - recovered.keys())
    if missing:
        print(json.dumps({"missing_required_variables": missing}), flush=True)
        raise RuntimeError("Missing required current interpolation")
    if any("\n" in value or "\r" in value for value in recovered.values()):
        raise RuntimeError("Unsupported multiline environment")
    env_path.write_text("".join(key + "='" + value.replace("'", "\\'") + "'\n" for key, value in sorted(recovered.items())), encoding="utf-8")
    env_path.chmod(0o600)
    prepared = compose[:2] + ["--env-file", str(env_path)] + compose[2:]
    rendered = json.loads(command(prepared + ["config", "--format", "json"], cwd=STACK))["services"]["php-backend"]
    existing = dict(item.split("=", 1) for item in current["Config"]["Env"])
    # Image-default PATH/PHP build flags need not appear in Compose; every
    # explicitly rendered service value must exactly match the running service.
    mismatched = sorted(key for key, value in rendered.get("environment", {}).items() if str(value or "") != existing.get(key, ""))
    expected_service_keys = set(environment_dict(raw["services"]["php-backend"].get("environment")))
    if mismatched or not expected_service_keys.issubset(existing):
        print(json.dumps({"mismatched_php_environment_keys": mismatched, "missing_php_environment_keys": sorted(expected_service_keys - existing.keys())}), flush=True)
        raise RuntimeError("Rendered PHP environment changed")
    base_image = json.loads(command(["docker", "image", "inspect", current["Config"]["Image"]]))[0]
    predicted = dict(entry.split("=", 1) for entry in base_image["Config"].get("Env", []))
    predicted.update({key: str(value or "") for key, value in rendered.get("environment", {}).items()})
    full_difference = sorted(key for key in existing.keys() | predicted.keys() if existing.get(key) != predicted.get(key))
    if full_difference:
        print(json.dumps({"mismatched_full_php_environment_keys": full_difference}), flush=True)
        raise RuntimeError("Rendered PHP image-default environment changed")
    mounts = {(mount["Destination"], mount["Source"], not mount["RW"]) for mount in current["Mounts"]}
    desired_mounts = {(mount["target"], mount["source"], bool(mount.get("read_only", False))) for mount in rendered.get("volumes", [])}
    networks = set(current["NetworkSettings"]["Networks"])
    desired_networks = {raw["networks"][name].get("name", "imstack_" + name) for name in rendered.get("networks", {})}
    ports = {(port, binding["HostIp"], binding["HostPort"]) for port, bindings in (current["HostConfig"].get("PortBindings") or {}).items() for binding in bindings or []}
    desired_ports = {(str(port["target"]) + "/" + port.get("protocol", "tcp"), port.get("host_ip", ""), str(port["published"])) for port in rendered.get("ports", [])}
    if mounts != desired_mounts or networks != desired_networks or ports != desired_ports:
        print(json.dumps({"mounts_equal": mounts == desired_mounts, "networks_equal": networks == desired_networks, "ports_equal": ports == desired_ports}), flush=True)
        raise RuntimeError("Rendered PHP runtime topology changed")
    print(json.dumps({"interpolation_variables_recovered": len(recovered), "php_environment_verified": len(expected_service_keys), "mounts_networks_ports": "unchanged"}), flush=True)
    return prepared


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", required=True)
    parser.add_argument("--image", required=True)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()
    if os.geteuid() != 0:
        raise RuntimeError("Run through sudo on the isolated test host")
    if not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file():
        raise RuntimeError("Missing required test virtual host")
    if "172.31.46.63" not in command(["hostname", "-I"]).split():
        raise RuntimeError("Not the authorized test machine")
    stage = Path(args.stage).resolve(strict=True)
    if stage.parent != Path("/tmp") or not stage.name.startswith("linkx-call-state-"):
        raise RuntimeError("Unexpected staging directory")
    if not re.fullmatch(r"linkx-test-php:call-state-[a-z0-9-]+", args.image):
        raise RuntimeError("Unexpected test image name")
    expected = {}
    for relative in FILES:
        source = stage / relative
        if source.is_symlink() or not source.is_file() or stage not in source.resolve().parents:
            raise RuntimeError("Incomplete or escaped patch stage")
        expected[relative] = hashlib.sha256(source.read_bytes()).hexdigest()
    if not (stage / "Dockerfile.call-state-patch").is_file():
        raise RuntimeError("Patch Dockerfile missing")
    current = inspect(PHP)
    if not current["Config"]["Image"].startswith("linkx-test-php:"):
        raise RuntimeError("Unexpected PHP base image")
    environment = dict(item.split("=", 1) for item in current["Config"]["Env"])
    if (environment.get("DATABASE_HOSTNAME") != "mysql-php"
            or environment.get("DATABASE_DATABASE") != "openim"
            or environment.get("REDIS_HOST") != "redis"
            or environment.get("REDIS_SELECT", "0") != "0"):
        raise RuntimeError("Test database or Redis isolation mismatch")
    network = current["NetworkSettings"]["Networks"].get("imstack_imnet")
    if not network:
        raise RuntimeError("Missing isolated test network")
    for dependency in ("imstack-mysql-php-1", "imstack-redis-1"):
        if "imstack_imnet" not in inspect(dependency)["NetworkSettings"]["Networks"]:
            raise RuntimeError("Test dependency network mismatch")
    if any(mount["Destination"] == "/var/www/html" for mount in current["Mounts"]):
        raise RuntimeError("Unexpected application bind mount")
    labels = current["Config"]["Labels"]
    if labels.get("com.docker.compose.project.working_dir") != str(STACK):
        raise RuntimeError("Unexpected compose workspace")
    override = STACK / "compose.call-state-test.yml"
    if WORKER in command(["docker", "ps", "-a", "--format", "{{.Names}}"]).splitlines():
        raise RuntimeError("Call-state deployment already exists; review before replacement")
    override_text = "services:\n  php-backend:\n    image: " + args.image + "\n"
    if override.exists() and (not args.resume or override.read_text(encoding="utf-8") != override_text):
        raise RuntimeError("Unexpected existing call-state override")
    print(json.dumps({"stage": str(stage), "base_image": current["Config"]["Image"],
                      "image": args.image, "hashes": expected, "apply": args.apply}), flush=True)
    if not args.apply:
        return
    if not args.resume:
        command(["docker", "build", "--build-arg", "BASE_IMAGE=" + current["Config"]["Image"],
                 "-f", str(stage / "Dockerfile.call-state-patch"), "-t", args.image, str(stage)])
    # Persist only the scoped source files; never rsync-delete a live source tree.
    source_root = STACK / "openim-php-backend"
    for relative in FILES:
        target = source_root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(stage / relative, target)
    override.write_text(override_text, encoding="utf-8")
    compose = ["docker", "compose", "-p", "imstack", "-f", str(STACK / "compose.prod.yml"),
               "-f", str(STACK / "compose.live-test.yml"), "-f", str(override)]
    with tempfile.TemporaryDirectory(prefix="linkx-call-compose-env-", dir="/tmp") as env_dir:
        prepared = compose_with_current_environment(compose, current, Path(env_dir) / "compose.env")
        command(prepared + ["up", "-d", "--no-deps", "php-backend"], cwd=STACK)
    deployed = inspect(PHP)
    if deployed["Config"]["Image"] != args.image or not deployed["State"]["Running"]:
        raise RuntimeError("Test backend did not start with the expected image")
    # Environment travels only through a root-private temporary file. No shell
    # expansion, argument-list secrets, full inspect output, or retained env copy.
    with tempfile.TemporaryDirectory(prefix="linkx-call-env-", dir="/tmp") as env_dir:
        env_path = Path(env_dir) / "worker.env"
        if any("\n" in entry or "\r" in entry for entry in deployed["Config"]["Env"]):
            raise RuntimeError("Unsupported multiline container environment")
        env_path.write_text("\n".join(deployed["Config"]["Env"]) + "\n", encoding="utf-8")
        env_path.chmod(0o600)
        command(["docker", "run", "-d", "--name", WORKER, "--restart", "unless-stopped",
                 "--network", "imstack_imnet", "--volumes-from", PHP + ":ro", "--env-file", str(env_path),
                 "--label", "linkx.scope=test", "--label", "linkx.role=call-expiry-worker",
                 args.image, "sh", "docker/call-expiry-scheduler.sh"])
    for container in (PHP, WORKER):
        actual = command(["docker", "exec", container, "sha256sum"] + ["/var/www/html/" + item for item in FILES])
        observed = {line.split(None, 1)[1].removeprefix("/var/www/html/"): line.split(None, 1)[0]
                    for line in actual.splitlines()}
        if observed != expected:
            raise RuntimeError("Deployed code hash mismatch")
    healthy = False
    for _ in range(20):
        logs = command(["docker", "logs", "--tail", "10", WORKER])
        if "Call expiry complete." in logs:
            healthy = True
            break
        time.sleep(1)
    if not healthy:
        raise RuntimeError("Expiry worker has not completed a successful cycle")
    print(json.dumps({"result": "DEPLOYED_TEST_ONLY", "php_running": inspect(PHP)["State"]["Running"],
                      "worker_running": inspect(WORKER)["State"]["Running"],
                      "worker_restart": inspect(WORKER)["HostConfig"]["RestartPolicy"]["Name"],
                      "worker_cycle": "observed", "hashes_verified": len(FILES)}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # subprocess stderr can contain connection credentials: do not print it.
        frames = traceback.extract_tb(error.__traceback__)
        print(json.dumps({"result": "FAILED", "error_class": type(error).__name__, "location": [{"file": Path(frame.filename).name, "line": frame.lineno, "function": frame.name} for frame in frames]}), flush=True)
        raise SystemExit(1)

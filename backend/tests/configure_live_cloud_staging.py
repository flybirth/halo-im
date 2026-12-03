"""Configure only the isolated test PHP/live-worker Cloud API environment.

Default: read-only host/runtime precheck, no stdin or temporary-file access.
Explicit --apply: stdin JSON {secret_id,secret_key}; values never enter argv,
stdout, diagnostics, Compose YAML, source code, or a build context. Stage this
file alongside the existing deploy_call_state/live_contract/live_expiry helpers.
No build, migration, backup, cloud write, room mutation, or production target.
Policy refusal is final: do not change transport/wrapping to bypass a denial.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile

from deploy_call_state_staging import command, inspect, compose_with_current_environment, PHP, WORKER, STACK
from deploy_live_contract_staging import environment, topology, schema_and_active_streams
from deploy_live_expiry_staging import LIVE_WORKER, NETWORK, validate_worker, worker_command, write_worker_environment


IMAGES = ("linkx-test-php:live-expiry-20261020-v2", "linkx-test-php:live-expiry-20261020-v3")
OVERLAYS = ("compose.prod.yml", "compose.live-test.yml", "compose.call-state-test.yml",
            "compose.group-token-test.yml", "compose.android-push-test.yml", "compose.live-contract-test.yml",
            "compose.live-expiry-test.yml")
NEW_OVERLAY = STACK / "compose.live-cloud-test.yml"
SECRET_DIR = STACK / ".secrets"
SECRET_FILE = SECRET_DIR / "live-cloud-test.env"
PUSH_DOMAIN = "235454.push.tlivecloud.com"
ALLOWED_ENV = {"TENCENT_LIVE_SECRET_ID", "TENCENT_LIVE_SECRET_KEY", "TENCENT_LIVE_PUSH_DOMAIN"}
EXPECTED_OTHER_CONTAINERS = 15
CONFIG_KEYS = ("Image", "User", "Entrypoint", "Cmd", "WorkingDir", "ExposedPorts", "Volumes",
               "StopSignal", "Healthcheck", "Tty", "OpenStdin", "StdinOnce")
STAGE = "argument_validation"


class RuntimeContractError(RuntimeError):
    def __init__(self, differences):
        super().__init__("Runtime contract differs")
        self.differences = differences


def set_stage(name):
    global STAGE
    STAGE = name


def changed_names(before, after):
    # Names only; unexpected/nonidentifier keys are counted, never echoed.
    keys = [key for key in before.keys() | after.keys() if before.get(key) != after.get(key)]
    return {"keys": sorted(key for key in keys if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.-]{0,100}", key)),
            "redactedKeyCount": sum(not bool(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.-]{0,100}", key)) for key in keys)}


class SafeParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse's default includes rejected argv verbatim.
        raise RuntimeError("Invalid configuration-script arguments")


def read_credentials(stream):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError("Duplicate credential field")
            result[key] = value
        return result
    try:
        raw = stream.read(8193)
        if not isinstance(raw, bytes) or len(raw) > 8192:
            raise ValueError("Credential input too large")
        values = json.loads(raw.decode("utf-8"), object_pairs_hook=unique)
        if (not isinstance(values, dict) or set(values) != {"secret_id", "secret_key"}
                or not isinstance(values["secret_id"], str) or not isinstance(values["secret_key"], str)
                or not re.fullmatch(r"AKID[A-Za-z0-9]{12,64}", values["secret_id"])
                or not re.fullmatch(r"[A-Za-z0-9]{16,128}", values["secret_key"])):
            raise ValueError("Invalid credential shape")
        return values
    except Exception:
        raise RuntimeError("Invalid stdin credential shape") from None


def additions(credentials):
    return {"TENCENT_LIVE_SECRET_ID": credentials["secret_id"],
            "TENCENT_LIVE_SECRET_KEY": credentials["secret_key"],
            "TENCENT_LIVE_PUSH_DOMAIN": PUSH_DOMAIN}


def private_file(path, content):
    # O_EXCL + mode at creation: never a world-readable transient secret file.
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(str(path), flags, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)


def overlay_text(env_path):
    # JSON scalar quoting is valid YAML; paths cannot inject extra YAML keys.
    return "services:\n  php-backend:\n    env_file:\n      - " + json.dumps(str(env_path)) + "\n"


def validate_new_paths(secret_dir=SECRET_DIR, secret_file=SECRET_FILE, overlay=NEW_OVERLAY):
    for target in (secret_file, overlay):
        if target.exists() or target.is_symlink():
            raise RuntimeError("Target configuration already exists; refuse overwrite")
    if secret_dir.exists() or secret_dir.is_symlink():
        info = secret_dir.lstat()
        if (not stat.S_ISDIR(info.st_mode) or secret_dir.is_symlink()
                or info.st_uid != 0 or info.st_gid != 0 or stat.S_IMODE(info.st_mode) != 0o700):
            raise RuntimeError("Existing secret directory is not root-private")


def validate_delta(before, after, wanted):
    if set(wanted) != ALLOWED_ENV or any(before.get(key, "") != "" for key in ALLOWED_ENV):
        raise RuntimeError("Refuse existing or unexpected Cloud API configuration")
    expected = dict(before)
    expected.update(wanted)
    if after != expected:
        raise RuntimeError("Candidate changes environment beyond three reviewed keys")


def validate_candidate(base, candidate, image_defaults, current, wanted, image):
    # Compare every other Compose service and project setting, not just PHP env.
    base_copy = json.loads(json.dumps(base))
    candidate_copy = json.loads(json.dumps(candidate))
    old_php = base_copy["services"]["php-backend"]
    new_php = candidate_copy["services"]["php-backend"]
    if new_php.get("image") != image or old_php.get("image") != image:
        raise RuntimeError("Cloud configuration must not change image")
    predicted = dict(image_defaults)
    predicted.update({key: str(value or "") for key, value in new_php.get("environment", {}).items()})
    validate_delta(current, predicted, wanted)
    new_php["environment"] = old_php.get("environment", {})
    # Compose versions either omit env_file after resolving it, or retain its
    # path metadata. The generated overlay itself contains only env_file.
    old_php.pop("env_file", None)
    new_php.pop("env_file", None)
    if candidate_copy != base_copy:
        raise RuntimeError("Candidate changes Compose topology or another service")
    return predicted


def assert_runtime_preserved(before, after, wanted_env, php=False):
    differences = {"running": after["State"]["Running"], "imageEqual": before["Image"] == after["Image"],
                   "topologyEqual": topology(before) == topology(after),
                   "environment": changed_names(wanted_env, environment(after)),
                   "hostConfig": changed_names(before["HostConfig"], after["HostConfig"]),
                   "configKeys": [key for key in CONFIG_KEYS if before["Config"].get(key) != after["Config"].get(key)]}
    old_labels = dict(before["Config"].get("Labels") or {})
    new_labels = dict(after["Config"].get("Labels") or {})
    if php:
        for key in ("com.docker.compose.config-hash", "com.docker.compose.project.config_files"):
            old_labels.pop(key, None)
            new_labels.pop(key, None)
        # Compose may attach the exact replaced container ID. Do not accept an
        # arbitrary value or ignore other labels; this is not a security bypass.
        replacement = new_labels.get("com.docker.compose.replace")
        exact_container = replacement == before.get("Id") and re.fullmatch(r"[a-f0-9]{64}", before.get("Id", ""))
        exact_service_instance = (replacement == "php-backend-1"
                                  and old_labels.get("com.docker.compose.service") == "php-backend"
                                  and old_labels.get("com.docker.compose.container-number") == "1"
                                  and new_labels.get("com.docker.compose.service") == "php-backend"
                                  and new_labels.get("com.docker.compose.container-number") == "1")
        if exact_container or exact_service_instance:
            old_labels.pop("com.docker.compose.replace", None)
            new_labels.pop("com.docker.compose.replace", None)
    differences["labels"] = changed_names(old_labels, new_labels)
    if (not differences["running"] or not differences["imageEqual"] or not differences["topologyEqual"]
            or any(differences[name]["keys"] or differences[name]["redactedKeyCount"] for name in ("environment", "hostConfig", "labels"))
            or differences["configKeys"]):
        raise RuntimeContractError(differences)


def validate_live_identity(live, php, image, expected_id=None):
    validate_worker(live, php, image)
    labels = live["Config"].get("Labels") or {}
    host = live["HostConfig"]
    if (live.get("Name") != "/" + LIVE_WORKER or live["Image"] != php["Image"]
            or labels.get("linkx.scope") != "test" or labels.get("linkx.role") != "live-expiry-worker"
            or live["Config"].get("Entrypoint") != ["sh"]
            or live["Config"].get("Cmd") != ["docker/live-expiry-scheduler.sh"]
            or host.get("Privileged") or host.get("CapAdd") or host.get("CapDrop") != ["ALL"]
            or host.get("SecurityOpt") != ["no-new-privileges"] or host.get("PidsLimit") != 64
            or (expected_id is not None and live["Id"] != expected_id)):
        raise RuntimeError("Unreviewed live worker identity/security")


def source_snapshot(container):
    # Source hashes only, not application execution/configuration or .env reads.
    program = r'''$root="/var/www/html/"; $out=[];
foreach(["app","config","route"] as $dir){
 foreach(new RecursiveIteratorIterator(new RecursiveDirectoryIterator($root.$dir,FilesystemIterator::SKIP_DOTS)) as $file){
  if($file->isFile() && !$file->isLink() && $file->getExtension()==="php"){
   $relative=substr($file->getPathname(),strlen($root)); $out[$relative]=hash_file("sha256",$file->getPathname());
  }
 }
}
foreach(["docker/call-expiry-scheduler.sh","docker/live-expiry-scheduler.sh"] as $path){$out[$path]=hash_file("sha256",$root.$path);}
ksort($out); echo json_encode($out);'''
    values = json.loads(command(["docker", "exec", container, "php", "-r", program]))
    if (not isinstance(values, dict) or len(values) < 90
            or any(not isinstance(value, str) or not re.fullmatch(r"[a-f0-9]{64}", value) for value in values.values())):
        raise RuntimeError("Incomplete source-hash snapshot")
    return values


def overlay_hashes():
    hashes = {}
    for name in OVERLAYS:
        path = STACK / name
        if path.is_symlink() or not path.is_file() or path.resolve().parent != STACK:
            raise RuntimeError("Missing or symlinked reviewed Compose overlay")
        hashes[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return hashes


def no_active_rooms():
    if schema_and_active_streams():
        raise RuntimeError("Active test rooms require a separate impact review; no mutation performed")


def other_identities():
    names = command(["docker", "ps", "-a", "--filter", "label=com.docker.compose.project=imstack", "--format", "{{.Names}}"])
    others = {}
    for name in sorted(set(names.splitlines()) | {WORKER}):
        if name in {PHP, LIVE_WORKER}:
            continue
        current = inspect(name)
        if not current["State"]["Running"]:
            raise RuntimeError("Another test service is not running")
        others[name] = current["Id"]
    if len(others) != EXPECTED_OTHER_CONTAINERS:
        raise RuntimeError("Unexpected test-service inventory")
    return others


def precheck(image):
    if (image not in IMAGES or os.geteuid() != 0 or os.getegid() != 0 or STACK.is_symlink() or STACK.resolve() != STACK
            or not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file()
            or "172.31.46.63" not in command(["hostname", "-I"]).split()):
        raise RuntimeError("Not the reviewed test host/image")
    current, live = inspect(PHP), inspect(LIVE_WORKER)
    if not current["State"]["Running"] or current["Config"]["Image"] != image:
        raise RuntimeError("Reviewed PHP image is not running")
    image_info = json.loads(command(["docker", "image", "inspect", image]))[0]
    if image_info["Id"] != current["Image"]:
        raise RuntimeError("Image tag differs from running immutable image")
    labels = current["Config"].get("Labels") or {}
    if (labels.get("com.docker.compose.project") != "imstack"
            or labels.get("com.docker.compose.project.working_dir") != str(STACK)
            or labels.get("com.docker.compose.project.config_files", "").split(",") != [str(STACK / name) for name in OVERLAYS]):
        raise RuntimeError("Expected seven-overlay test deployment")
    env = environment(current)
    if (env.get("DATABASE_HOSTNAME") != "mysql-php" or env.get("DATABASE_DATABASE") != "openim"
            or env.get("REDIS_HOST") != "redis" or env.get("REDIS_SELECT", "0") != "0"
            or env.get("ANDROID_PUSH_WS_URL") != "wss://test.linkx.buzz/android-push/ws"
            or set(current["NetworkSettings"]["Networks"]) != {NETWORK}
            or any(m["Destination"] == "/var/www/html" for m in current["Mounts"])):
        raise RuntimeError("Test data/network isolation mismatch")
    if any(env.get(key, "") != "" for key in ALLOWED_ENV):
        raise RuntimeError("Cloud configuration already exists; refuse to replace it")
    validate_live_identity(live, current, image)
    others = other_identities()
    if live["Id"] in others.values():
        raise RuntimeError("Live-worker identity overlaps protected services")
    hashes = overlay_hashes()
    if (STACK / "compose.live-expiry-test.yml").read_text(encoding="utf-8") != "services:\n  php-backend:\n    image: " + image + "\n":
        raise RuntimeError("Unexpected expiry image overlay")
    validate_new_paths()
    sources = source_snapshot(PHP)
    if source_snapshot(LIVE_WORKER) != sources:
        raise RuntimeError("PHP/live worker source versions differ")
    no_active_rooms()
    return {"php": current, "live": live, "others": others, "overlays": hashes,
            "sources": sources, "image_defaults": environment(image_info)}


def verify_unchanged(state):
    if inspect(PHP)["Id"] != state["php"]["Id"]:
        raise RuntimeError("PHP changed during preparation")
    validate_live_identity(inspect(LIVE_WORKER), state["php"], state["php"]["Config"]["Image"], state["live"]["Id"])
    if other_identities() != state["others"] or overlay_hashes() != state["overlays"]:
        raise RuntimeError("Another service/overlay changed during preparation")
    if source_snapshot(PHP) != state["sources"] or source_snapshot(LIVE_WORKER) != state["sources"]:
        raise RuntimeError("Application source changed during preparation")
    no_active_rooms()


def persist_exact_file(source, target, mode):
    if target not in {SECRET_FILE, NEW_OVERLAY} or target.exists() or target.is_symlink():
        raise RuntimeError("Refuse unreviewed file target or overwrite")
    # --delete is deliberately file-scoped: never synchronize/delete .secrets/.
    command(["rsync", "--checksum", "--dirs", "--delete", "--perms", "--chmod=F" + mode, str(source), str(target)])
    info = target.lstat()
    if (not stat.S_ISREG(info.st_mode) or target.is_symlink() or info.st_uid != 0 or info.st_gid != 0
            or stat.S_IMODE(info.st_mode) != int(mode, 8) or source.read_bytes() != target.read_bytes()):
        raise RuntimeError("Persisted configuration permissions/content mismatch")


def replace_live_worker(state, deployed, image, env_file, uid, gid):
    old = state["live"]
    if (not re.fullmatch(r"[a-f0-9]{64}", old["Id"]) or old["Id"] in state["others"].values()
            or LIVE_WORKER == WORKER):
        raise RuntimeError("Unsafe live worker replacement identity")
    validate_live_identity(inspect(LIVE_WORKER), state["php"], image, old["Id"])
    command(["docker", "stop", "--time", "20", old["Id"]])
    stopped = inspect(LIVE_WORKER)
    if stopped["Id"] != old["Id"] or stopped["State"]["Running"] or stopped.get("Name") != "/" + LIVE_WORKER:
        raise RuntimeError("Stopped worker identity changed; refuse removal")
    command(["docker", "rm", old["Id"]])
    write_worker_environment(deployed, env_file)
    command(worker_command(image, env_file, uid, gid))


def apply_configuration(state, image, credentials):
    set_stage("prepare_candidate")
    wanted = additions(credentials)
    before_env = environment(state["php"])
    compose = ["docker", "compose", "-p", "imstack"]
    for name in OVERLAYS:
        compose += ["-f", str(STACK / name)]
    with tempfile.TemporaryDirectory(prefix="linkx-live-cloud-private-", dir="/tmp") as directory:
        private = Path(directory)
        os.chmod(private, 0o700)
        secret = private / "live-cloud-test.env"
        private_file(secret, "".join(key + "=" + wanted[key] + "\n" for key in sorted(wanted)))
        prepared = compose_with_current_environment(compose, state["php"], private / "compose.env")
        baseline = json.loads(command(prepared + ["config", "--format", "json"], cwd=STACK))
        candidate = private / "candidate.yml"
        private_file(candidate, overlay_text(secret))
        rendered = json.loads(command(prepared + ["-f", str(candidate), "config", "--format", "json"], cwd=STACK))
        set_stage("validate_candidate")
        expected_env = validate_candidate(baseline, rendered, state["image_defaults"], before_env, wanted, image)
        uid = command(["docker", "exec", PHP, "id", "-u", "www-data"])
        gid = command(["docker", "exec", PHP, "id", "-g", "www-data"])
        worker_command(image, private / "worker.env", uid, gid)
        verify_unchanged(state)
        set_stage("persist_configuration")
        validate_new_paths()
        if not SECRET_DIR.exists():
            SECRET_DIR.mkdir(mode=0o700)
        validate_new_paths()
        persist_exact_file(secret, SECRET_FILE, "600")
        permanent_overlay = private / "compose.live-cloud-test.yml"
        private_file(permanent_overlay, overlay_text(SECRET_FILE))
        persist_exact_file(permanent_overlay, NEW_OVERLAY, "644")
        deployment = prepared + ["-f", str(NEW_OVERLAY)]
        durable_rendered = json.loads(command(deployment + ["config", "--format", "json"], cwd=STACK))
        set_stage("validate_durable_configuration")
        validate_candidate(baseline, durable_rendered, state["image_defaults"], before_env, wanted, image)
        verify_unchanged(state)
        set_stage("recreate_php")
        command(deployment + ["up", "-d", "--no-deps", "--force-recreate", "--no-build", "--pull", "never", "php-backend"], cwd=STACK)
        deployed = inspect(PHP)
        set_stage("verify_recreated_php")
        assert_runtime_preserved(state["php"], deployed, expected_env, php=True)
        if source_snapshot(PHP) != state["sources"]:
            raise RuntimeError("Recreated PHP source changed")
        if (deployed["Config"]["Labels"].get("com.docker.compose.project.config_files", "").split(",")
                != [str(STACK / name) for name in OVERLAYS] + [str(NEW_OVERLAY)]):
            raise RuntimeError("PHP does not retain the reviewed new overlay")
        if other_identities() != state["others"] or overlay_hashes() != state["overlays"]:
            raise RuntimeError("Other services/configuration changed")
        no_active_rooms()
        set_stage("replace_live_worker")
        replace_live_worker(state, deployed, image, private / "worker.env", uid, gid)
        live = inspect(LIVE_WORKER)
        set_stage("verify_recreated_live_worker")
        validate_live_identity(live, deployed, image)
        assert_runtime_preserved(state["live"], live, expected_env)
        if source_snapshot(LIVE_WORKER) != state["sources"] or other_identities() != state["others"]:
            raise RuntimeError("Recreated live source or protected service changed")
    return {"result": "CONFIGURED_TEST_ONLY", "imageUnchanged": True, "sourceHashesUnchanged": len(state["sources"]),
            "environmentKeysChanged": sorted(ALLOWED_ENV), "otherContainersUnchanged": len(state["others"]),
            "callWorkerUnchanged": True, "secretMode": "root:root 0600", "secretDirectoryMode": "0700",
            "temporaryFilesRemoved": True, "cloudPermissionAcceptance": "separate_read_only_probe_required",
            "releaseAcceptanceComplete": False, "directRoomWrites": False}


def main(argv=None, input_stream=None):
    set_stage("argument_validation")
    parser = SafeParser()
    parser.add_argument("--expected-image", choices=IMAGES, default=IMAGES[0])
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)
    set_stage("precheck")
    state = precheck(args.expected_image)
    if not args.apply:
        print(json.dumps({"result": "PRECHECK_PASSED", "apply": False, "scope": "test-php-and-live-worker-three-env-keys",
                          "image": args.expected_image, "otherContainers": len(state["others"]),
                          "stdinRead": False, "filesystemWrites": False, "candidateRenderPerformed": False}), flush=True)
        return
    credentials = read_credentials(input_stream if input_stream is not None else sys.stdin.buffer)
    previous_umask = os.umask(0o077)
    try:
        print(json.dumps(apply_configuration(state, args.expected_image, credentials)), flush=True)
    finally:
        credentials.clear()
        os.umask(previous_umask)


def entrypoint(argv=None, input_stream=None):
    try:
        main(argv, input_stream)
        return 0
    except Exception as error:
        # No repr/message/traceback/argv/subprocess output: these may hold secrets.
        evidence = {"result": "FAILED", "errorClass": type(error).__name__, "stage": STAGE,
                    "stateMayBePartial": True, "automaticRetry": False}
        if isinstance(error, RuntimeContractError):
            evidence["runtimeDifferences"] = error.differences
        print(json.dumps(evidence), flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(entrypoint())

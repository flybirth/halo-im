"""Finish only the verified old live worker after PHP gained Cloud API env.

Default is a read-only diagnostic. --apply replaces only the exact acknowledged
live worker. Never recreates PHP, persists/overwrites configuration, takes a
backup, calls cloud APIs, or writes business rows. No historical PHP snapshot
exists: diagnostics explicitly do NOT claim historical HostConfig comparison.
"""
import io
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile

import configure_live_cloud_staging as config


def private_existing(path, mode, directory=False):
    info = path.lstat()
    valid_type = stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode)
    if (not valid_type or path.is_symlink() or info.st_uid != 0 or info.st_gid != 0
            or stat.S_IMODE(info.st_mode) != mode):
        raise RuntimeError("Unexpected existing configuration ownership or mode")


def persisted_configuration():
    private_existing(config.SECRET_DIR, 0o700, directory=True)
    private_existing(config.SECRET_FILE, 0o600)
    private_existing(config.NEW_OVERLAY, 0o644)
    raw = config.SECRET_FILE.read_bytes()
    if len(raw) > 8192:
        raise RuntimeError("Unexpected secret file size")
    values = {}
    for line in raw.decode("utf-8").splitlines():
        key, separator, value = line.partition("=")
        if not separator or key in values:
            raise RuntimeError("Unexpected persisted configuration shape")
        values[key] = value
    if set(values) != config.ALLOWED_ENV or values.get("TENCENT_LIVE_PUSH_DOMAIN") != config.PUSH_DOMAIN:
        raise RuntimeError("Unexpected persisted configuration keys or domain")
    config.read_credentials(io.BytesIO(json.dumps({"secret_id": values["TENCENT_LIVE_SECRET_ID"],
                                                  "secret_key": values["TENCENT_LIVE_SECRET_KEY"]}).encode()))
    if raw != "".join(key + "=" + values[key] + "\n" for key in sorted(values)).encode():
        raise RuntimeError("Unexpected persisted file formatting")
    overlay = config.NEW_OVERLAY.read_bytes()
    if overlay != config.overlay_text(config.SECRET_FILE).encode():
        raise RuntimeError("Unexpected existing Cloud API overlay")
    return values, raw, overlay


def precheck_partial(image, php_id, worker_id):
    config.set_stage("partial_identity_precheck")
    if (image not in config.IMAGES or not re.fullmatch(r"[a-f0-9]{64}", php_id)
            or not re.fullmatch(r"[a-f0-9]{64}", worker_id) or php_id == worker_id
            or os.geteuid() != 0 or os.getegid() != 0 or config.STACK.is_symlink()
            or config.STACK.resolve() != config.STACK
            or not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file()
            or "172.31.46.63" not in config.command(["hostname", "-I"]).split()):
        raise RuntimeError("Not the reviewed partial test deployment")
    php, live = config.inspect(config.PHP), config.inspect(config.LIVE_WORKER)
    if php["Id"] != php_id or live["Id"] != worker_id or not php["State"]["Running"]:
        raise RuntimeError("Acknowledged runtime identity changed")
    image_info = json.loads(config.command(["docker", "image", "inspect", image]))[0]
    if php["Config"]["Image"] != image or php["Image"] != image_info["Id"]:
        raise RuntimeError("Unexpected PHP image")
    labels = php["Config"].get("Labels") or {}
    if (labels.get("com.docker.compose.project") != "imstack"
            or labels.get("com.docker.compose.project.working_dir") != str(config.STACK)
            or labels.get("com.docker.compose.project.config_files", "").split(",")
            != [str(config.STACK / name) for name in config.OVERLAYS] + [str(config.NEW_OVERLAY)]):
        raise RuntimeError("Expected exact eight-overlay PHP deployment")
    wanted, raw, overlay = persisted_configuration()
    env = config.environment(php)
    if (env.get("DATABASE_HOSTNAME") != "mysql-php" or env.get("DATABASE_DATABASE") != "openim"
            or env.get("REDIS_HOST") != "redis" or env.get("REDIS_SELECT", "0") != "0"
            or env.get("ANDROID_PUSH_WS_URL") != "wss://test.linkx.buzz/android-push/ws"
            or set(php["NetworkSettings"]["Networks"]) != {config.NETWORK}
            or any(m["Destination"] == "/var/www/html" for m in php["Mounts"])):
        raise RuntimeError("Test data/network isolation mismatch")
    config.validate_delta(config.environment(live), env, wanted)
    # This is a validation reference only, not a claimed old PHP snapshot.
    reference = dict(php, Config=dict(php["Config"], Env=list(live["Config"]["Env"])))
    config.validate_live_identity(live, reference, image, worker_id)
    others = config.other_identities()
    if worker_id in others.values() or php_id in others.values():
        raise RuntimeError("Acknowledged identity overlaps another service")
    hashes = config.overlay_hashes()
    if (config.STACK / "compose.live-expiry-test.yml").read_text(encoding="utf-8") != "services:\n  php-backend:\n    image: " + image + "\n":
        raise RuntimeError("Unexpected expiry image overlay")
    sources = config.source_snapshot(config.PHP)
    if config.source_snapshot(config.LIVE_WORKER) != sources:
        raise RuntimeError("PHP/live worker source mismatch")
    config.no_active_rooms()
    return {"php": php, "live": live, "reference": reference, "others": others, "overlays": hashes,
            "sources": sources, "wanted": wanted, "secret_bytes": raw, "overlay_bytes": overlay}


def verify_partial_unchanged(state):
    php = config.inspect(config.PHP)
    if php["Id"] != state["php"]["Id"]:
        raise RuntimeError("PHP changed during worker recovery")
    config.assert_runtime_preserved(state["php"], php, config.environment(state["php"]))
    config.validate_live_identity(config.inspect(config.LIVE_WORKER), state["reference"],
                                  php["Config"]["Image"], state["live"]["Id"])
    if config.other_identities() != state["others"] or config.overlay_hashes() != state["overlays"]:
        raise RuntimeError("Other service or original overlay changed")
    _, raw, overlay = persisted_configuration()
    if raw != state["secret_bytes"] or overlay != state["overlay_bytes"]:
        raise RuntimeError("Persisted Cloud API configuration changed")
    if config.source_snapshot(config.PHP) != state["sources"] or config.source_snapshot(config.LIVE_WORKER) != state["sources"]:
        raise RuntimeError("Sources changed during worker recovery")
    config.no_active_rooms()


def diagnostic(state):
    label = (state["php"]["Config"].get("Labels") or {}).get("com.docker.compose.replace")
    return {"result": "PARTIAL_STATE_VERIFIED", "phpAlreadyConfigured": True, "oldWorkerVerified": True,
            "environmentKeysDifferent": sorted(config.ALLOWED_ENV), "sourceHashesEqual": len(state["sources"]),
            "otherContainersRunning": len(state["others"]), "activeRooms": 0,
            "composeReplaceLabelPresent": label is not None,
            "composeReplaceReferenceIsContainerId": bool(isinstance(label, str) and re.fullmatch(r"[a-f0-9]{64}", label)),
            "historicalPhpRuntimeComparisonAvailable": False, "originalFailureCauseProven": False,
            "filesystemWrites": False, "stdinRead": False, "automaticRetry": False}


def resume_worker(state, image):
    config.set_stage("render_current_eight_overlay_contract")
    compose = ["docker", "compose", "-p", "imstack"]
    for path in [config.STACK / name for name in config.OVERLAYS] + [config.NEW_OVERLAY]:
        compose += ["-f", str(path)]
    with tempfile.TemporaryDirectory(prefix="linkx-live-cloud-recovery-", dir="/tmp") as directory:
        private = Path(directory)
        os.chmod(private, 0o700)
        # Renders current Compose and checks every PHP env/default, mount,
        # network and port. No compose up, build, pull or PHP replacement.
        config.compose_with_current_environment(compose, state["php"], private / "compose.env")
        uid = config.command(["docker", "exec", config.PHP, "id", "-u", "www-data"])
        gid = config.command(["docker", "exec", config.PHP, "id", "-g", "www-data"])
        config.worker_command(image, private / "worker.env", uid, gid)
        expected_tmpfs = {"/tmp": "rw,nosuid,nodev,noexec,size=16m,mode=1777",
                          "/var/www/html/runtime": f"rw,nosuid,nodev,noexec,size=32m,uid={uid},gid={gid},mode=0770"}
        if state["live"]["HostConfig"].get("Tmpfs") != expected_tmpfs:
            raise RuntimeError("Worker tmpfs contract differs from reviewed run command")
        config.set_stage("recheck_partial_state_before_worker_replacement")
        verify_partial_unchanged(state)
        config.set_stage("replace_exact_old_live_worker_only")
        replacement = dict(state, php=state["reference"])
        config.replace_live_worker(replacement, state["php"], image, private / "worker.env", uid, gid)
        config.set_stage("verify_resumed_worker")
        live, php = config.inspect(config.LIVE_WORKER), config.inspect(config.PHP)
        if php["Id"] != state["php"]["Id"]:
            raise RuntimeError("PHP identity changed during worker replacement")
        config.assert_runtime_preserved(state["php"], php, config.environment(state["php"]))
        config.validate_live_identity(live, php, image)
        config.assert_runtime_preserved(state["live"], live, config.environment(php))
        if (config.source_snapshot(config.LIVE_WORKER) != state["sources"]
                or config.source_snapshot(config.PHP) != state["sources"]
                or config.other_identities() != state["others"] or config.overlay_hashes() != state["overlays"]):
            raise RuntimeError("Source or protected service changed during recovery")
        _, raw, overlay = persisted_configuration()
        if raw != state["secret_bytes"] or overlay != state["overlay_bytes"]:
            raise RuntimeError("Persisted configuration changed during recovery")
    return {"result": "WORKER_RECOVERY_COMPLETE", "phpRecreated": False, "persistedFilesChanged": False,
            "workerEnvironmentMatchesPhp": True, "otherContainersUnchanged": len(state["others"]),
            "sourceHashesUnchanged": len(state["sources"]), "workerSecurityUnchanged": True,
            "historicalPhpRuntimeComparisonAvailable": False, "temporaryFilesRemoved": True,
            "directRoomWrites": False, "releaseAcceptanceComplete": False}


def main(argv=None):
    config.set_stage("recovery_argument_validation")
    parser = config.SafeParser()
    parser.add_argument("--expected-image", choices=config.IMAGES, default=config.IMAGES[0])
    parser.add_argument("--expected-php-id", required=True)
    parser.add_argument("--expected-worker-id", required=True)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)
    state = precheck_partial(args.expected_image, args.expected_php_id, args.expected_worker_id)
    if not args.apply:
        print(json.dumps(diagnostic(state)), flush=True)
        return
    previous_umask = os.umask(0o077)
    try:
        print(json.dumps(resume_worker(state, args.expected_image)), flush=True)
    finally:
        os.umask(previous_umask)
        state.clear()


def entrypoint(argv=None):
    try:
        main(argv)
        return 0
    except Exception as error:
        evidence = {"result": "FAILED", "errorClass": type(error).__name__, "stage": config.STAGE,
                    "stateMayBePartial": True, "automaticRetry": False}
        if isinstance(error, config.RuntimeContractError):
            evidence["runtimeDifferences"] = error.differences
        print(json.dumps(evidence), flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(entrypoint())

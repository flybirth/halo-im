"""Reviewed live-expiry patch for the isolated test host; default is read-only.

Stage the exact canonical PATCH/CHECKS/TOOLS paths, this script, the two existing
deployment helpers and Dockerfile.live-expiry-patch, plus manifest.json mapping
only PAYLOAD + Dockerfile to SHA256. --apply recreates only test php-backend and
starts one independent live worker. It never replaces the call expiry worker.
--upgrade-existing-expiry explicitly upgrades the reviewed v1 image/worker to
the fixed v2 tag; without that flag an existing live worker is always rejected.
No backups, pruning, migrations, secrets in output or production targets.
An execution-policy denial must not be bypassed or retried through a wrapper.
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

from deploy_call_state_staging import command, inspect, compose_with_current_environment, PHP, WORKER, STACK
from deploy_live_contract_staging import environment, topology, source_hashes, semantic_lines, schema_and_active_streams, check_active_streams


BASE = "linkx-test-php:live-contract-20261020"
UPGRADE_BASE = "linkx-test-php:live-expiry-20261020"
UPGRADE_IMAGE = "linkx-test-php:live-expiry-20261020-v2"
CLOUD_IMAGE = "linkx-test-php:live-expiry-20261020-v3"
PATCH = (
    "app/controller/LiveController.php", "app/service/LiveInteractionService.php",
    "app/service/LiveExpiryService.php", "app/service/LiveExpiryPolicy.php",
    "app/command/ExpireLives.php", "config/console.php", "docker/live-expiry-scheduler.sh",
    "app/service/TencentLiveService.php", "config/tencent_live.php",
)
CHECKS = ("tests/verify_live_runtime_contract.php", "tests/test_live_expiry_policy.php",
          "tests/verify_tencent_live_stream_state.php", "tests/verify_live_expiry_redis_prefix.php",
          "tests/verify_live_host_terminal_race.php", "tests/verify_live_expiry_command_reporting.php")
# Copied and syntax-checked only. These require separately reviewed parameters /
# database scope; never execute them during build or as automatic source checks.
TOOLS = ("tests/verify_live_cloud_status.php", "tests/verify_live_expiry_integration.php")
PAYLOAD = PATCH + CHECKS + TOOLS
DOCKERFILE = "Dockerfile.live-expiry-patch"
PRESERVE = (
    "route/app.php", "app/service/RealtimeEventService.php",
    "app/service/TencentRtcService.php", "app/service/I18nService.php",
    "app/controller/CallController.php", "app/service/CallStateService.php", "app/command/ExpireCalls.php",
    "docker/call-expiry-scheduler.sh", "app/service/OpenImService.php", "OpenImSdk/src/Core/Utils.php",
    "app/controller/PushController.php", "app/service/PushDeviceService.php", "app/service/AndroidPushService.php",
    "app/service/AuthSessionService.php", "app/service/MeetingPermissionApplyService.php", "app/middleware/JwtAuth.php",
    "config/tencent_rtc.php", "config/database.php",
)
COMPOSE_FILES = (
    "compose.prod.yml", "compose.live-test.yml", "compose.call-state-test.yml",
    "compose.group-token-test.yml", "compose.android-push-test.yml", "compose.live-contract-test.yml",
)
LIVE_WORKER = "imstack-live-expiry-scheduler-test"
NETWORK = "imstack_imnet"
EXPECTED_OTHER_CONTAINERS = 15
STAGE_NAME_PATTERN = r"linkx-live-expiry-[A-Za-z0-9-]+"


def deployment_scope(upgrade, image, cloud_v3=False):
    if cloud_v3:
        if upgrade or image != CLOUD_IMAGE:
            raise RuntimeError("Only the explicit cloud-configured v2-to-v3 upgrade is allowed")
        return UPGRADE_IMAGE, COMPOSE_FILES + ("compose.live-expiry-test.yml", "compose.live-cloud-test.yml")
    if upgrade:
        if image != UPGRADE_IMAGE:
            raise RuntimeError("Only the reviewed v1-to-v2 expiry upgrade is allowed")
        return UPGRADE_BASE, COMPOSE_FILES + ("compose.live-expiry-test.yml",)
    if not re.fullmatch(r"linkx-test-php:live-expiry-[a-z0-9-]+", image):
        raise RuntimeError("Unexpected candidate image")
    return BASE, COMPOSE_FILES


def validate_existing_overlay(path, upgrade, cloud_v3=False):
    if upgrade or cloud_v3:
        if path.is_symlink() or not path.is_file():
            raise RuntimeError("Reviewed v1 live expiry overlay is missing or symlinked")
        expected_image = UPGRADE_IMAGE if cloud_v3 else UPGRADE_BASE
        if path.read_text(encoding="utf-8") != "services:\n  php-backend:\n    image: " + expected_image + "\n":
            raise RuntimeError("Existing live expiry overlay differs from reviewed v1 image-only patch")
    elif path.exists() or path.is_symlink():
        raise RuntimeError("Live expiry overlay already exists; review instead of replacing")


def validated_manifest(stage):
    manifest = stage / "manifest.json"
    if manifest.is_symlink() or not manifest.is_file():
        raise RuntimeError("Missing or symlinked manifest")
    expected = json.loads(manifest.read_text(encoding="utf-8-sig"))
    if not isinstance(expected, dict) or set(expected) != set(PAYLOAD + (DOCKERFILE,)):
        raise RuntimeError("Unexpected live-expiry manifest scope")
    for relative, digest in expected.items():
        source = stage / relative
        if not isinstance(digest, str) or not re.fullmatch(r"[a-f0-9]{64}", digest):
            raise RuntimeError("Invalid patch digest")
        if source.is_symlink() or not source.is_file() or stage not in source.resolve(strict=True).parents:
            raise RuntimeError("Patch containment mismatch")
        if any(parent.is_symlink() for parent in source.parents if parent != stage and stage in parent.parents):
            raise RuntimeError("Symlinked patch parent")
        if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Patch digest mismatch")
    return expected


def materialize_context(stage, context):
    """Copy only already-validated payload; never include helpers, env or secrets."""
    for relative in PAYLOAD:
        target = context / "payload" / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(stage / relative, target)
        target.chmod(0o644)
    shutil.copyfile(stage / DOCKERFILE, context / DOCKERFILE)


def safe_build_progress(line):
    """Do not forward arbitrary build stderr: even failed processes may log env."""
    legacy = re.match(r"^Step (\d+)/(\d+) : (ARG|FROM|WORKDIR|COPY|RUN)\b", line.strip())
    if legacy:
        return "Build step " + legacy[1] + "/" + legacy[2] + ": " + legacy[3]
    buildkit = re.match(r"^#(\d+) (DONE(?: [0-9.]+s)?|CACHED|ERROR)(?:\s|$)", line.strip())
    if buildkit:
        return "Build step #" + buildkit[1] + ": " + buildkit[2]
    if line.strip().startswith("Sending build context to Docker daemon"):
        return "Sending reviewed payload build context"
    for relative in PAYLOAD:
        if line.strip() == "No syntax errors detected in " + relative:
            return "PHP lint PASS: " + relative
    if re.fullmatch(r"Successfully built [a-f0-9]+", line.strip()):
        return "Candidate image build complete"
    return None


def build_image(context, image, upgrade=False, cloud_v3=False):
    base, _ = deployment_scope(upgrade, image, cloud_v3)
    args = ["docker", "build", "--build-arg", "BASE_IMAGE=" + base,
            "-f", str(context / DOCKERFILE), "-t", image, str(context)]
    process = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    try:
        for line in process.stdout:
            safe = safe_build_progress(line)
            if safe:
                print(safe, flush=True)
        if process.wait() != 0:
            raise RuntimeError("Candidate build failed; raw subprocess output withheld")
    finally:
        process.stdout.close()
        if process.poll() is None:
            process.terminate()
            process.wait()


def worker_command(image, env_path, uid, gid):
    if not re.fullmatch(r"[1-9][0-9]*", str(uid)) or not re.fullmatch(r"[1-9][0-9]*", str(gid)):
        raise RuntimeError("Worker identity must be non-root")
    return ["docker", "run", "-d", "--name", LIVE_WORKER, "--restart", "unless-stopped",
            "--user", "www-data", "--network", NETWORK, "--read-only", "--cap-drop", "ALL",
            "--security-opt", "no-new-privileges", "--pids-limit", "64",
            "--tmpfs", "/tmp:rw,nosuid,nodev,noexec,size=16m,mode=1777",
            "--tmpfs", f"/var/www/html/runtime:rw,nosuid,nodev,noexec,size=32m,uid={uid},gid={gid},mode=0770",
            "--env-file", str(env_path), "--label", "linkx.scope=test", "--label", "linkx.role=live-expiry-worker",
            "--entrypoint", "sh", image, "docker/live-expiry-scheduler.sh"]


def write_worker_environment(current, path):
    entries = current["Config"]["Env"]
    if any("\n" in entry or "\r" in entry or "\x00" in entry for entry in entries):
        raise RuntimeError("Unsupported worker environment")
    path.write_text("\n".join(entries) + "\n", encoding="utf-8")
    path.chmod(0o600)


def verify_other_containers(identities):
    for name, identity in identities.items():
        observed = inspect(name)
        if observed["Id"] != identity or not observed["State"]["Running"]:
            raise RuntimeError("Existing call worker or unrelated container changed")


def validate_worker(worker, deployed, image):
    if not worker["State"]["Running"] or worker["Config"]["Image"] != image:
        raise RuntimeError("Live worker did not start with candidate")
    host = worker["HostConfig"]
    if (worker["Config"].get("User") != "www-data" or environment(worker) != environment(deployed)
            or set(worker["NetworkSettings"]["Networks"]) != {NETWORK}
            or host.get("RestartPolicy", {}).get("Name") != "unless-stopped"
            or not host.get("ReadonlyRootfs") or host.get("PortBindings")
            or any(mount.get("Type") != "tmpfs" or mount.get("Destination") not in {"/tmp", "/var/www/html/runtime"} for mount in worker.get("Mounts", []))
            or set(host.get("Tmpfs", {})) != {"/tmp", "/var/www/html/runtime"}):
        raise RuntimeError("Live worker runtime differs from reviewed isolation")


def existing_live_worker(current, expected_id=None, base_image=UPGRADE_BASE):
    if base_image not in {UPGRADE_BASE, UPGRADE_IMAGE}:
        raise RuntimeError("Unreviewed live worker base image")
    worker = inspect(LIVE_WORKER)
    validate_worker(worker, current, base_image)
    labels = worker["Config"].get("Labels") or {}
    if (worker.get("Name") != "/" + LIVE_WORKER or worker.get("Image") != current["Image"]
            or labels.get("linkx.scope") != "test" or labels.get("linkx.role") != "live-expiry-worker"
            or worker["Config"].get("Entrypoint") != ["sh"]
            or worker["Config"].get("Cmd") != ["docker/live-expiry-scheduler.sh"]
            or (expected_id is not None and worker["Id"] != expected_id)):
        raise RuntimeError("Existing live worker identity changed")
    return worker


def replace_old_live_worker(current, expected_id, call_worker_id, base_image=UPGRADE_BASE):
    """Remove only the explicitly verified old live worker; no force/pruning."""
    if not re.fullmatch(r"[a-f0-9]{64}", expected_id) or expected_id == call_worker_id or LIVE_WORKER == WORKER:
        raise RuntimeError("Refusing unsafe live worker replacement identity")
    existing_live_worker(current, expected_id, base_image)
    command(["docker", "stop", "--time", "20", expected_id])
    stopped = inspect(LIVE_WORKER)
    if stopped["Id"] != expected_id or stopped["State"]["Running"] or stopped.get("Name") != "/" + LIVE_WORKER:
        raise RuntimeError("Stopped live worker identity changed; refusing removal")
    command(["docker", "rm", expected_id])


COUNT_KEYS = ("checked", "expired", "observing", "active", "unknown", "fresh", "raced", "failed")


def worker_cycle_evidence(logs):
    """A completed cycle is process evidence, not proof of cloud readiness.

    Return only fixed, non-sensitive fields. Require an explicit configuration
    result even for an empty database; zero work must not imply cloud readiness.
    Read newest first so an old PASS cannot mask a newer FAILED/PARTIAL cycle.
    """
    for line in reversed(logs.splitlines()):
        try:
            payload = json.loads(line)
        except (TypeError, ValueError):
            continue
        if not isinstance(payload, dict) or payload.get("job") != "live:expire":
            continue
        counts = payload.get("counts")
        if (payload.get("status") not in {"PASS", "PARTIAL"}
                or type(payload.get("cloud_configured")) is not bool
                or not isinstance(counts, dict)
                or any(type(counts.get(key)) is not int or counts[key] < 0 for key in COUNT_KEYS)):
            return None
        return {"status":payload["status"], "cloudConfigured":payload["cloud_configured"],
                "counts":{key:counts[key] for key in COUNT_KEYS}}
    return None


def deployment_evidence(cycle):
    counts = cycle["counts"]
    observed = counts["active"] + counts["observing"] + counts["expired"]
    blocked = not cycle["cloudConfigured"] or counts["unknown"] > 0 or counts["failed"] > 0
    if not cycle["cloudConfigured"]:
        reason = "cloud_configuration_missing"
    elif counts["unknown"]:
        reason = "cloud_state_unknown"
    elif counts["failed"]:
        reason = "worker_reconciliation_failed"
    else:
        reason = "cloud_queries_observed" if observed else "cloud_queries_not_exercised"
    return {
        "result":"LIVE_CLOUD_VERIFICATION_BLOCKED" if blocked else "DEPLOYED_TEST_ONLY",
        "deployed":True, "deploymentStatus":"DEPLOYED_TEST_ONLY",
        "liveWorkerCycle":cycle["status"], "liveWorkerCounts":counts,
        "cloudConfigured":cycle["cloudConfigured"], "cloudReadiness":not blocked and observed > 0,
        "cloudVerificationReason":reason, "cloudStateObservations":observed,
        # A successful job does not establish end-to-end broadcast acceptance.
        "releaseAcceptanceComplete":False,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", required=True)
    parser.add_argument("--image", required=True)
    parser.add_argument("--ack-active-stream", action="append", default=[])
    parser.add_argument("--apply", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--upgrade-existing-expiry", action="store_true")
    mode.add_argument("--upgrade-cloud-ready-v3", action="store_true")
    args = parser.parse_args()
    supplied = Path(args.stage)
    stage = supplied.resolve(strict=True)
    if supplied.is_symlink() or os.geteuid() != 0 or stage.parent != Path("/tmp") or not re.fullmatch(STAGE_NAME_PATTERN, stage.name):
        raise RuntimeError("Unexpected test staging context")
    upgrading = args.upgrade_existing_expiry or args.upgrade_cloud_ready_v3
    base, overlays = deployment_scope(args.upgrade_existing_expiry, args.image, args.upgrade_cloud_ready_v3)
    if any(not re.fullmatch(r"live_[a-f0-9]{20}", value) for value in args.ack_active_stream):
        raise RuntimeError("Expected exact reviewed active stream IDs")
    if not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file() or "172.31.46.63" not in command(["hostname", "-I"]).split():
        raise RuntimeError("Not the authorized test host")
    expected = validated_manifest(stage)
    current, call_worker = inspect(PHP), inspect(WORKER)
    if current["Config"]["Image"] != base or not current["State"]["Running"] or not call_worker["State"]["Running"]:
        raise RuntimeError("Expected reviewed base or call worker is not running")
    if json.loads(command(["docker", "image", "inspect", base]))[0]["Id"] != current["Image"]:
        raise RuntimeError("Base image tag differs from running image")
    names = command(["docker", "ps", "-a", "--format", "{{.Names}}"])
    old_live_worker = None
    if upgrading:
        if LIVE_WORKER not in names.splitlines():
            raise RuntimeError("Explicit upgrade requires the existing reviewed live worker")
        old_live_worker = existing_live_worker(current, base_image=base)
        if old_live_worker["Id"] == call_worker["Id"]:
            raise RuntimeError("Live worker must never identify the call worker")
    elif LIVE_WORKER in names.splitlines():
        raise RuntimeError("Live expiry worker already exists; review instead of replacing")
    labels = current["Config"]["Labels"]
    config_files = [str(STACK / item) for item in overlays]
    if labels.get("com.docker.compose.project") != "imstack" or labels.get("com.docker.compose.project.working_dir") != str(STACK) or labels.get("com.docker.compose.project.config_files", "").split(",") != config_files:
        raise RuntimeError("Existing compose overlays differ from reviewed deployment mode")
    before_env = environment(current)
    if before_env.get("DATABASE_HOSTNAME") != "mysql-php" or before_env.get("DATABASE_DATABASE") != "openim" or before_env.get("REDIS_HOST") != "redis" or before_env.get("REDIS_SELECT", "0") != "0" or before_env.get("ANDROID_PUSH_WS_URL") != "wss://test.linkx.buzz/android-push/ws":
        raise RuntimeError("Test database, Redis or push isolation changed")
    if set(current["NetworkSettings"]["Networks"]) != {NETWORK} or any(mount["Destination"] == "/var/www/html" for mount in current["Mounts"]):
        raise RuntimeError("Unexpected test backend network or root bind mount")
    console = command(["docker", "exec", PHP, "cat", "/var/www/html/config/console.php"])
    if semantic_lines(console, "'live:expire'") != semantic_lines((stage / "config/console.php").read_text(encoding="utf-8-sig"), "'live:expire'"):
        raise RuntimeError("Console patch changes unrelated commands")
    preserved = source_hashes(["docker", "exec", PHP], PRESERVE)
    project_names = command(["docker", "ps", "--filter", "label=com.docker.compose.project=imstack", "--format", "{{.Names}}"])
    others = {name: inspect(name)["Id"] for name in project_names.splitlines() if name not in {PHP, LIVE_WORKER}}
    others[WORKER] = call_worker["Id"]
    if len(others) != EXPECTED_OTHER_CONTAINERS:
        raise RuntimeError("Unexpected number of unrelated existing test containers")
    active = schema_and_active_streams()
    check_active_streams(active, args.ack_active_stream)
    override = STACK / "compose.live-expiry-test.yml"
    validate_existing_overlay(override, args.upgrade_existing_expiry, args.upgrade_cloud_ready_v3)
    print(json.dumps({"result":"PRECHECK_PASSED", "apply":args.apply, "scope":"test-php-and-live-expiry-worker",
                      "baseImage":base, "candidateImage":args.image, "patchHashes":expected,
                      "upgradeExistingExpiry":upgrading,
                      "oldLiveWorkerId":old_live_worker["Id"] if old_live_worker else None,
                      "acknowledgedActiveStreams":active, "preservedFileCount":len(preserved),
                      "otherContainers":len(others), "migration":"not-needed-and-not-performed"}), flush=True)
    if not args.apply:
        return
    with tempfile.TemporaryDirectory(prefix="linkx-live-expiry-build-", dir="/tmp") as directory:
        context = Path(directory)
        materialize_context(stage, context)
        build_image(context, args.image, args.upgrade_existing_expiry, args.upgrade_cloud_ready_v3)
    candidate = ["docker", "run", "--rm", "--network", "none", "--entrypoint"]
    for check in CHECKS:
        result = json.loads(command(candidate + ["php", args.image, check]))
        if result.get("status") != "PASS":
            raise RuntimeError("Candidate source contract failed")
    candidate_payload = command(candidate + ["sha256sum", args.image] + ["/var/www/html/" + path for path in PAYLOAD])
    if {line.split(None,1)[1].removeprefix("/var/www/html/"):line.split(None,1)[0] for line in candidate_payload.splitlines()} != {relative:expected[relative] for relative in PAYLOAD}:
        raise RuntimeError("Candidate patch payload hash mismatch")
    candidate_hashes = command(candidate + ["sha256sum", args.image] + ["/var/www/html/" + path for path in PRESERVE])
    if {line.split(None,1)[1].removeprefix("/var/www/html/"):line.split(None,1)[0] for line in candidate_hashes.splitlines()} != preserved:
        raise RuntimeError("Candidate changed unrelated source")
    uid = command(candidate + ["id", args.image, "-u", "www-data"])
    gid = command(candidate + ["id", args.image, "-g", "www-data"])
    worker_command(args.image, Path("/tmp/not-used-precheck.env"), uid, gid)
    compose = ["docker", "compose", "-p", "imstack"]
    for config_file in config_files:
        compose += ["-f", config_file]
    with tempfile.TemporaryDirectory(prefix="linkx-live-expiry-env-", dir="/tmp") as directory:
        private = Path(directory)
        prepared = compose_with_current_environment(compose, current, private / "compose.env")
        candidate_override = private / "compose.live-expiry-test.yml"
        candidate_override.write_text("services:\n  php-backend:\n    image: " + args.image + "\n", encoding="utf-8")
        rendered = json.loads(command(prepared + ["-f",str(candidate_override),"config","--format","json"],cwd=STACK))["services"]["php-backend"]
        image = json.loads(command(["docker","image","inspect",args.image]))[0]
        predicted = dict(entry.split("=",1) for entry in image["Config"].get("Env",[]))
        predicted.update({key:str(value or "") for key,value in rendered.get("environment",{}).items()})
        if predicted != before_env or rendered["image"] != args.image:
            raise RuntimeError("Candidate changes PHP runtime environment")
        check_active_streams(schema_and_active_streams(), args.ack_active_stream)
        if inspect(PHP)["Id"] != current["Id"]:
            raise RuntimeError("Test PHP changed during preparation")
        verify_other_containers(others)
        validate_existing_overlay(override, args.upgrade_existing_expiry, args.upgrade_cloud_ready_v3)
        if old_live_worker:
            existing_live_worker(current, old_live_worker["Id"], base)
        command(["rsync","--checksum","--dirs","--delete",str(candidate_override),str(override)])
        deployment_compose = prepared if upgrading else prepared + ["-f",str(override)]
        command(deployment_compose + ["up","-d","--no-deps","php-backend"],cwd=STACK)
        deployed = inspect(PHP)
        if not deployed["State"]["Running"] or deployed["Config"]["Image"] != args.image or environment(deployed) != before_env or topology(deployed) != topology(current):
            raise RuntimeError("Deployed PHP differs from reviewed candidate")
        if source_hashes(["docker","exec",PHP],PAYLOAD) != {relative:expected[relative] for relative in PAYLOAD}:
            raise RuntimeError("Deployed patch hash mismatch")
        if source_hashes(["docker","exec",PHP],PRESERVE) != preserved:
            raise RuntimeError("Deployed unrelated files changed")
        # Worker startup itself enables expiry. Recheck active rooms immediately
        # before this boundary, not only before the PHP recreation.
        check_active_streams(schema_and_active_streams(), args.ack_active_stream)
        worker_env = private / "worker.env"
        write_worker_environment(deployed, worker_env)
        if old_live_worker:
            verify_other_containers(others)
            replace_old_live_worker(current, old_live_worker["Id"], call_worker["Id"], base)
        command(worker_command(args.image,worker_env,uid,gid))
    live_worker = inspect(LIVE_WORKER)
    validate_worker(live_worker,deployed,args.image)
    if source_hashes(["docker","exec",LIVE_WORKER],PAYLOAD) != {relative:expected[relative] for relative in PAYLOAD}:
        raise RuntimeError("Live worker patch hash mismatch")
    cycle = None
    for _ in range(30):
        cycle = worker_cycle_evidence(command(["docker","logs","--tail","10",LIVE_WORKER]))
        if cycle is not None:
            break
        time.sleep(1)
    if cycle is None:
        raise RuntimeError("Live expiry worker has not completed a structured PASS/PARTIAL cycle")
    validate_worker(inspect(LIVE_WORKER),deployed,args.image)
    verify_other_containers(others)
    for check in CHECKS:
        if json.loads(command(["docker","exec",PHP,"php",check])).get("status") != "PASS":
            raise RuntimeError("Deployed source contract failed")
    source_root = STACK / "openim-php-backend"
    for relative in PATCH:
        target = source_root / relative
        if target.is_symlink() or source_root not in target.resolve().parents:
            raise RuntimeError("Unexpected host source target")
        target.parent.mkdir(parents=True,exist_ok=True)
        command(["rsync","--checksum","--dirs","--delete",str(stage/relative),str(target)])
    print(json.dumps({**deployment_evidence(cycle), "image":args.image,
                      "sourceHashesVerified":len(PAYLOAD), "preservedFiles":len(preserved),
                      "environmentUnchanged":True, "phpTopologyUnchanged":True,
                      "otherContainerIdsUnchanged":len(others), "liveWorkerUser":"www-data",
                      "callWorkerUnchanged":True,
                      "oldLiveWorkerReplaced":bool(old_live_worker),
                      "migrationPerformed":False, "expiryEnabledForAcknowledgedTestRooms":True}),flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(json.dumps({"result":"FAILED", "errorClass":type(error).__name__,
                          "locations":[{"file":Path(frame.filename).name,"line":frame.lineno}
                                       for frame in traceback.extract_tb(error.__traceback__)]}),flush=True)
        raise SystemExit(1)

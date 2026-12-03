"""Offline deployment safety tests; no Docker, SSH, network or service writes."""
import contextlib
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import deploy_live_expiry_staging as release


class LiveExpiryDeploymentTest(unittest.TestCase):
    def test_cloud_v3_requires_explicit_mode_and_exact_configured_v2_base(self):
        base, overlays = release.deployment_scope(False, release.CLOUD_IMAGE, True)
        self.assertEqual(base, release.UPGRADE_IMAGE)
        self.assertEqual(overlays, release.COMPOSE_FILES + ("compose.live-expiry-test.yml", "compose.live-cloud-test.yml"))
        self.assertEqual(len(overlays), 8)
        for upgrade, image in [(True, release.CLOUD_IMAGE), (False, release.UPGRADE_IMAGE), (False, "production:latest")]:
            with self.subTest(upgrade=upgrade, image=image), self.assertRaises(RuntimeError):
                release.deployment_scope(upgrade, image, True)

    def test_cloud_v3_overlay_cannot_replace_unreviewed_source_image(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "compose.live-expiry-test.yml"
            target.write_text("services:\n  php-backend:\n    image: " + release.UPGRADE_IMAGE + "\n", encoding="utf-8")
            release.validate_existing_overlay(target, False, True)
            target.write_text("services:\n  php-backend:\n    image: " + release.UPGRADE_BASE + "\n", encoding="utf-8")
            with self.assertRaises(RuntimeError):
                release.validate_existing_overlay(target, False, True)

    def old_worker_fixture(self):
        current = {"Config":{"Env":["A=synthetic-private"]}, "Image":"sha256:" + "c" * 64}
        worker = {"Id":"a" * 64, "Name":"/" + release.LIVE_WORKER, "Image":current["Image"],
                  "Config":{"Image":release.UPGRADE_BASE, "User":"www-data", "Env":["A=synthetic-private"],
                            "Entrypoint":["sh"], "Cmd":["docker/live-expiry-scheduler.sh"],
                            "Labels":{"linkx.scope":"test", "linkx.role":"live-expiry-worker"}},
                  "State":{"Running":True}, "Mounts":[], "NetworkSettings":{"Networks":{"imstack_imnet":{}}},
                  "HostConfig":{"RestartPolicy":{"Name":"unless-stopped"}, "ReadonlyRootfs":True,
                                "PortBindings":{}, "Tmpfs":{"/tmp":"safe", "/var/www/html/runtime":"safe"}}}
        return current, worker

    def test_upgrade_is_explicit_fixed_base_and_fixed_v2_target(self):
        base, overlays = release.deployment_scope(True, release.UPGRADE_IMAGE)
        self.assertEqual(base, "linkx-test-php:live-expiry-20261020")
        self.assertEqual(overlays, release.COMPOSE_FILES + ("compose.live-expiry-test.yml",))
        self.assertEqual(len(overlays), 7)
        self.assertEqual(release.deployment_scope(False, "linkx-test-php:live-expiry-test"), (release.BASE, release.COMPOSE_FILES))
        for image in [release.UPGRADE_BASE, "production:latest", "linkx-test-php:live-expiry-arbitrary", "linkx-test-php:live-expiry-20261020-v3"]:
            with self.subTest(image=image), self.assertRaises(RuntimeError):
                release.deployment_scope(True, image)

    def test_existing_overlay_can_only_be_the_exact_reviewed_v1_image(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "compose.live-expiry-test.yml"
            release.validate_existing_overlay(target, False)
            with self.assertRaises(RuntimeError):
                release.validate_existing_overlay(target, True)
            exact = "services:\n  php-backend:\n    image: " + release.UPGRADE_BASE + "\n"
            target.write_text(exact, encoding="utf-8")
            release.validate_existing_overlay(target, True)
            with self.assertRaises(RuntimeError):
                release.validate_existing_overlay(target, False)
            for text in [exact.replace(release.UPGRADE_BASE, "other:latest"), exact + "    privileged: true\n"]:
                target.write_text(text, encoding="utf-8")
                with self.assertRaises(RuntimeError):
                    release.validate_existing_overlay(target, True)

    def test_existing_worker_upgrade_checks_id_image_environment_and_role(self):
        current, original = self.old_worker_fixture()
        with patch.object(release, "inspect", return_value=original):
            self.assertEqual(release.existing_live_worker(current, original["Id"]), original)
        for field in ["id", "image", "env", "role", "name", "entrypoint", "command"]:
            worker = copy.deepcopy(original)
            if field == "id": worker["Id"] = "b" * 64
            if field == "image": worker["Image"] = "sha256:" + "d" * 64
            if field == "env": worker["Config"]["Env"] = ["A=changed"]
            if field == "role": worker["Config"]["Labels"]["linkx.role"] = "call-expiry-worker"
            if field == "name": worker["Name"] = "/" + release.WORKER
            if field == "entrypoint": worker["Config"]["Entrypoint"] = ["other"]
            if field == "command": worker["Config"]["Cmd"] = ["docker/call-expiry-scheduler.sh"]
            with self.subTest(field=field), patch.object(release, "inspect", return_value=worker), self.assertRaises(RuntimeError):
                release.existing_live_worker(current, original["Id"])

    def test_upgrade_only_stops_and_removes_verified_live_worker_by_id(self):
        current, worker = self.old_worker_fixture()
        stopped = copy.deepcopy(worker)
        stopped["State"]["Running"] = False
        with patch.object(release, "inspect", side_effect=[worker, stopped]) as inspect_mock, patch.object(release, "command") as command_mock:
            release.replace_old_live_worker(current, worker["Id"], "b" * 64)
            self.assertEqual(command_mock.call_args_list, [unittest.mock.call(["docker", "stop", "--time", "20", worker["Id"]]),
                                                         unittest.mock.call(["docker", "rm", worker["Id"]])])
            self.assertEqual(inspect_mock.call_args_list, [unittest.mock.call(release.LIVE_WORKER), unittest.mock.call(release.LIVE_WORKER)])

    def test_upgrade_refuses_call_worker_or_changed_identity_without_removal(self):
        current, worker = self.old_worker_fixture()
        with patch.object(release, "command") as command_mock, self.assertRaises(RuntimeError):
            release.replace_old_live_worker(current, worker["Id"], worker["Id"])
        command_mock.assert_not_called()
        wrong = copy.deepcopy(worker)
        wrong["Id"] = "d" * 64
        with patch.object(release, "inspect", return_value=wrong), patch.object(release, "command") as command_mock, self.assertRaises(RuntimeError):
            release.replace_old_live_worker(current, worker["Id"], "b" * 64)
        command_mock.assert_not_called()
        with patch.object(release, "inspect", side_effect=[worker, wrong]), patch.object(release, "command") as command_mock, self.assertRaises(RuntimeError):
            release.replace_old_live_worker(current, worker["Id"], "b" * 64)
        self.assertEqual(command_mock.call_args_list, [unittest.mock.call(["docker", "stop", "--time", "20", worker["Id"]])])

    def test_stage_name_accepts_mktemp_suffix_without_broadening_scope(self):
        for name in ["linkx-live-expiry-AbCd1234", "linkx-live-expiry-20261020"]:
            self.assertIsNotNone(release.re.fullmatch(release.STAGE_NAME_PATTERN, name))
        for name in ["linkx-live-expiry-", "other-AbCd1234", "linkx-live-expiry-../other", "linkx-live-expiry-x/child", "linkx-live-expiry-x;cmd"]:
            self.assertIsNone(release.re.fullmatch(release.STAGE_NAME_PATTERN, name))

    def make_stage(self, root):
        stage = Path(root) / "stage"
        stage.mkdir()
        manifest = {}
        for relative in release.PAYLOAD + (release.DOCKERFILE,):
            target = stage / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("synthetic:" + relative, encoding="utf-8")
            manifest[relative] = hashlib.sha256(target.read_bytes()).hexdigest()
        (stage / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        return stage, manifest

    def test_manifest_exact_scope_and_hashes(self):
        with tempfile.TemporaryDirectory() as directory:
            stage, expected = self.make_stage(directory)
            self.assertEqual(release.validated_manifest(stage), expected)

    def test_extra_sensitive_path_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            stage, expected = self.make_stage(directory)
            expected[".env"] = "0" * 64
            (stage / "manifest.json").write_text(json.dumps(expected), encoding="utf-8")
            with self.assertRaises(RuntimeError):
                release.validated_manifest(stage)

    def test_missing_or_tampered_file_is_rejected(self):
        for missing in (False, True):
            with self.subTest(missing=missing), tempfile.TemporaryDirectory() as directory:
                stage, _ = self.make_stage(directory)
                target = stage / release.PATCH[0]
                if missing:
                    target.unlink()
                else:
                    target.write_text("changed", encoding="utf-8")
                with self.assertRaises(RuntimeError):
                    release.validated_manifest(stage)

    def test_symlinked_file_and_parent_are_rejected(self):
        # Windows without Developer Mode may forbid symlink creation. The gate
        # itself is still exercised via a controlled Path.is_symlink result.
        with tempfile.TemporaryDirectory() as directory:
            stage, _ = self.make_stage(directory)
            for bad in [stage / release.PATCH[0], stage / "app"]:
                with self.subTest(path=bad), patch.object(Path, "is_symlink", lambda node: node == bad):
                    with self.assertRaises(RuntimeError):
                        release.validated_manifest(stage)

    def test_build_context_contains_only_reviewed_payload(self):
        with tempfile.TemporaryDirectory() as directory:
            stage, _ = self.make_stage(directory)
            (stage / ".env").write_text("DO_NOT_COPY=synthetic-private", encoding="utf-8")
            (stage / "helper.py").write_text("not payload", encoding="utf-8")
            context = Path(directory) / "build"
            context.mkdir()
            release.materialize_context(stage, context)
            observed = {item.relative_to(context).as_posix() for item in context.rglob("*") if item.is_file()}
            self.assertEqual(observed, {"payload/" + item for item in release.PAYLOAD} | {release.DOCKERFILE})

    def test_dockerfile_uses_one_scoped_copy_and_checks_every_php_file(self):
        source = (Path(__file__).parents[1] / "docker" / release.DOCKERFILE).read_text(encoding="utf-8")
        copies = [line for line in source.splitlines() if line.startswith("COPY ")]
        self.assertEqual(copies, ["COPY payload/ /var/www/html/"])
        for relative in release.PATCH:
            if relative.endswith(".php"):
                self.assertIn("php -l " + relative, source)
        for relative in release.CHECKS:
            self.assertIn("php " + relative, source)
        self.assertIn("sh -n docker/live-expiry-scheduler.sh", source)

    def test_cloud_and_database_tools_are_never_automatic_build_checks(self):
        source = (Path(__file__).parents[1] / "docker" / release.DOCKERFILE).read_text(encoding="utf-8")
        self.assertEqual(set(release.TOOLS), {"tests/verify_live_cloud_status.php", "tests/verify_live_expiry_integration.php"})
        self.assertFalse(set(release.CHECKS) & set(release.TOOLS))
        self.assertTrue(set(release.TOOLS).issubset(release.PAYLOAD))
        for relative in release.TOOLS:
            self.assertIn("php -l " + relative, source)
            self.assertNotIn("php " + relative, source)

    def test_offline_tencent_sdk_fixture_is_an_automatic_candidate_check(self):
        relative = "tests/verify_tencent_live_stream_state.php"
        self.assertIn(relative, release.CHECKS)
        self.assertNotIn(relative, release.TOOLS)
        source = (Path(__file__).parents[1] / "docker" / release.DOCKERFILE).read_text(encoding="utf-8")
        self.assertIn("php " + relative, source)

    def test_offline_predis_prefix_fixture_is_an_automatic_candidate_check(self):
        relative = "tests/verify_live_expiry_redis_prefix.php"
        self.assertIn(relative, release.CHECKS)
        self.assertIn(relative, release.PAYLOAD)
        self.assertNotIn(relative, release.TOOLS)
        source = (Path(__file__).parents[1] / "docker" / release.DOCKERFILE).read_text(encoding="utf-8")
        self.assertIn("php " + relative, source)

    def test_build_progress_does_not_print_raw_environment_or_error(self):
        self.assertEqual(release.safe_build_progress("Step 4/5 : COPY payload/ /var/www/html/"), "Build step 4/5: COPY")
        self.assertEqual(release.safe_build_progress("#9 DONE 0.1s"), "Build step #9: DONE 0.1s")
        self.assertEqual(release.safe_build_progress("No syntax errors detected in config/console.php"), "PHP lint PASS: config/console.php")
        for unsafe in ["DATABASE_PASSWORD=secret", "ERROR token=private", "No syntax errors detected in /run/secrets/private.pem", "Step 8/8 : ENV SECRET=private"]:
            self.assertIsNone(release.safe_build_progress(unsafe))

    def test_worker_never_mounts_host_sources_or_uses_root_or_call_command(self):
        args = release.worker_command("linkx-test-php:live-expiry-test", Path("/tmp/private/worker.env"), "33", "33")
        self.assertEqual(args[args.index("--name") + 1], release.LIVE_WORKER)
        self.assertNotEqual(release.LIVE_WORKER, release.WORKER)
        self.assertEqual(args[args.index("--user") + 1], "www-data")
        self.assertEqual(args[args.index("--network") + 1], "imstack_imnet")
        self.assertEqual(args[args.index("--restart") + 1], "unless-stopped")
        self.assertIn("--read-only", args)
        for forbidden in ["--privileged", "--volumes-from", "--volume", "-v", "--mount", "-p", "--publish"]:
            self.assertNotIn(forbidden, args)
        self.assertEqual(args[-1], "docker/live-expiry-scheduler.sh")

    def test_nonroot_uid_gid_are_required(self):
        for uid, gid in [("0", "33"), ("33", "0"), ("root", "33"), ("33; bad", "33")]:
            with self.subTest(uid=uid, gid=gid), self.assertRaises(RuntimeError):
                release.worker_command("candidate", Path("safe.env"), uid, gid)

    def test_worker_environment_preserved_without_output(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()) as output:
            target = Path(directory) / "worker.env"
            release.write_worker_environment({"Config":{"Env":["DATABASE_PASSWORD=synthetic-secret", "PATH=/usr/bin"]}}, target)
            self.assertEqual(target.read_text(encoding="utf-8"), "DATABASE_PASSWORD=synthetic-secret\nPATH=/usr/bin\n")
            self.assertEqual(output.getvalue(), "")
            if os.name != "nt":
                self.assertEqual(target.stat().st_mode & 0o777, 0o600)

    def test_multiline_worker_environment_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "worker.env"
            with self.assertRaises(RuntimeError):
                release.write_worker_environment({"Config":{"Env":["TOKEN=one\nOTHER=two"]}}, target)
            self.assertFalse(target.exists())

    def test_existing_call_group_push_routes_and_six_overlays_are_preserved(self):
        self.assertFalse(set(release.PATCH) & set(release.PRESERVE))
        self.assertEqual(release.BASE, "linkx-test-php:live-contract-20261020")
        self.assertEqual(len(release.COMPOSE_FILES), 6)
        self.assertEqual(release.COMPOSE_FILES[-1], "compose.live-contract-test.yml")
        for relative in ["route/app.php", "app/command/ExpireCalls.php", "docker/call-expiry-scheduler.sh", "app/service/OpenImService.php", "app/service/PushDeviceService.php"]:
            self.assertIn(relative, release.PRESERVE)
        self.assertEqual(release.EXPECTED_OTHER_CONTAINERS, 15)

    def test_only_live_command_registration_may_change(self):
        existing = "'call:expire' => Call::class,\n'other' => Other::class,"
        candidate = existing + "\n'live:expire' => Live::class,"
        self.assertEqual(release.semantic_lines(existing, "'live:expire'"), release.semantic_lines(candidate, "'live:expire'"))
        self.assertNotEqual(release.semantic_lines(existing, "'live:expire'"), release.semantic_lines(candidate.replace("Call::class", "Wrong::class"), "'live:expire'"))

    def cycle_log(self, status="PASS", configured=True, **counts):
        values = dict.fromkeys(release.COUNT_KEYS, 0)
        values.update(counts)
        return json.dumps({"job":"live:expire", "status":status, "cloud_configured":configured, "counts":values})

    def test_worker_cycle_accepts_pass_or_partial_without_claiming_cloud_success(self):
        for status in ["PASS", "PARTIAL"]:
            evidence = release.worker_cycle_evidence(self.cycle_log(status, False, unknown=1))
            self.assertEqual(evidence["status"], status)
            self.assertFalse(evidence["cloudConfigured"])
        for logs in ['Live expiry complete.', '{"status":"PARTIAL","counts":{"failed":1}}', '{"status":"PASS"}', 'credentials and error']:
            self.assertIsNone(release.worker_cycle_evidence(logs))

    def test_cycle_requires_explicit_configuration_even_when_no_active_rooms(self):
        payload = json.loads(self.cycle_log())
        del payload["cloud_configured"]
        self.assertIsNone(release.worker_cycle_evidence(json.dumps(payload)))
        for configured in [False, True]:
            result = release.deployment_evidence(release.worker_cycle_evidence(self.cycle_log(configured=configured)))
            self.assertFalse(result["cloudReadiness"])
            self.assertFalse(result["releaseAcceptanceComplete"])
            self.assertEqual(result["result"], "DEPLOYED_TEST_ONLY" if configured else "LIVE_CLOUD_VERIFICATION_BLOCKED")
            self.assertTrue(result["deployed"])

    def test_unknown_and_failed_cloud_cycles_are_deployed_but_verification_blocked(self):
        for key in ["unknown", "failed"]:
            result = release.deployment_evidence(release.worker_cycle_evidence(self.cycle_log("PARTIAL", True, **{key:1})))
            self.assertEqual(result["result"], "LIVE_CLOUD_VERIFICATION_BLOCKED")
            self.assertEqual(result["deploymentStatus"], "DEPLOYED_TEST_ONLY")
            self.assertFalse(result["cloudReadiness"])
            self.assertFalse(result["releaseAcceptanceComplete"])

    def test_cloud_observation_is_not_full_release_acceptance(self):
        result = release.deployment_evidence(release.worker_cycle_evidence(self.cycle_log(active=1, checked=1)))
        self.assertEqual(result["result"], "DEPLOYED_TEST_ONLY")
        self.assertTrue(result["cloudReadiness"])
        self.assertEqual(result["cloudStateObservations"], 1)
        self.assertFalse(result["releaseAcceptanceComplete"])

    def test_newest_worker_cycle_cannot_be_hidden_by_old_pass(self):
        self.assertIsNone(release.worker_cycle_evidence(self.cycle_log() + '\n{"job":"live:expire","status":"FAILED"}'))
        observed = release.worker_cycle_evidence(self.cycle_log() + "\n" + self.cycle_log("PARTIAL", False, unknown=1))
        self.assertEqual(observed["status"], "PARTIAL")
        self.assertFalse(observed["cloudConfigured"])

    def test_worker_cycle_filters_untrusted_fields_and_rejects_invalid_counts(self):
        payload = json.loads(self.cycle_log())
        payload["cloud_reason"] = "DO_NOT_PRINT_SYNTHETIC_SECRET"
        self.assertNotIn("DO_NOT_PRINT_SYNTHETIC_SECRET", json.dumps(release.worker_cycle_evidence(json.dumps(payload))))
        for value in [-1, "0", True, None]:
            payload["counts"]["unknown"] = value
            self.assertIsNone(release.worker_cycle_evidence(json.dumps(payload)))

    def test_worker_runtime_rejects_host_mounts_and_changed_environment(self):
        deployed = {"Config":{"Env":["A=secret"]}}
        worker = {"Config":{"Image":"candidate", "User":"www-data", "Env":["A=secret"]}, "State":{"Running":True}, "Mounts":[],
                  "NetworkSettings":{"Networks":{"imstack_imnet":{}}}, "HostConfig":{"RestartPolicy":{"Name":"unless-stopped"}, "ReadonlyRootfs":True,
                  "PortBindings":{}, "Tmpfs":{"/tmp":"safe", "/var/www/html/runtime":"safe"}}}
        release.validate_worker(worker, deployed, "candidate")
        for change in ["mount", "env", "root", "ports", "network"]:
            bad = copy.deepcopy(worker)
            if change == "mount": bad["Mounts"] = [{"Type":"bind", "Destination":"/var/www/html"}]
            if change == "env": bad["Config"]["Env"] = ["A=other"]
            if change == "root": bad["Config"]["User"] = "root"
            if change == "ports": bad["HostConfig"]["PortBindings"] = {"8080/tcp":[{}]}
            if change == "network": bad["NetworkSettings"]["Networks"] = {"production":{}}
            with self.subTest(change=change), self.assertRaises(RuntimeError):
                release.validate_worker(bad, deployed, "candidate")

    def test_container_identity_and_running_state_must_both_remain(self):
        with patch.object(release, "inspect", return_value={"Id":"old", "State":{"Running":True}}):
            release.verify_other_containers({release.WORKER:"old"})
        for state in [{"Id":"new", "State":{"Running":True}}, {"Id":"old", "State":{"Running":False}}]:
            with patch.object(release, "inspect", return_value=state), self.assertRaises(RuntimeError):
                release.verify_other_containers({release.WORKER:"old"})

    def test_every_unreviewed_active_room_blocks(self):
        stream = "live_0123456789abcdefabcd"
        release.check_active_streams([{ "stream_id": stream }], [stream])
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(RuntimeError):
            release.check_active_streams([{ "stream_id": stream }], [])


if __name__ == "__main__":
    unittest.main()

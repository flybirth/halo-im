"""Synthetic offline regression: no real credentials, server or Docker access."""
import contextlib
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import configure_live_cloud_staging as config
import resume_live_cloud_worker_staging as recovery
import test_configure_live_cloud_staging as fixtures


class WorkerRecoveryTests(unittest.TestCase):
    def state(self):
        fixture = fixtures.LiveCloudConfigurationTests()
        php, live, image = fixture.runtime_fixture()
        wanted = config.additions(fixture.credentials())
        reference = copy.deepcopy(php)
        php["Config"]["Env"] += [key + "=" + value for key, value in wanted.items()]
        state = {"php": php, "live": live, "reference": reference, "others": {config.WORKER: "c" * 64},
                 "overlays": {"reviewed": "hash"}, "sources": {"app/synthetic.php": "d" * 64},
                 "wanted": wanted, "secret_bytes": b"synthetic-private", "overlay_bytes": b"synthetic-overlay"}
        return state, image

    def test_compose_replace_exact_old_id_or_service_number_only(self):
        state, _ = self.state()
        before = state["php"]
        before["Config"]["Labels"] = {"com.docker.compose.service": "php-backend", "com.docker.compose.container-number": "1"}
        for value in [before["Id"], "php-backend-1"]:
            after = copy.deepcopy(before)
            after["Config"]["Labels"]["com.docker.compose.replace"] = value
            config.assert_runtime_preserved(before, after, config.environment(before), php=True)
        for value in ["arbitrary", "php-backend-2", "mysql-php-1", "b" * 64]:
            after = copy.deepcopy(before)
            after["Config"]["Labels"]["com.docker.compose.replace"] = value
            with self.assertRaises(config.RuntimeContractError):
                config.assert_runtime_preserved(before, after, config.environment(before), php=True)
        after = copy.deepcopy(before)
        after["Config"]["Labels"].update({"com.docker.compose.replace": "php-backend-1", "com.docker.compose.service": "other"})
        with self.assertRaises(config.RuntimeContractError):
            config.assert_runtime_preserved(before, after, config.environment(before), php=True)

    def test_safe_runtime_diagnostic_shows_names_not_values(self):
        state, _ = self.state()
        before = state["php"]; after = copy.deepcopy(before)
        after["HostConfig"]["ContainerIDFile"] = "synthetic-sensitive-path"
        after["Config"]["Env"].append("DATABASE_PASSWORD=synthetic-sensitive-value")
        after["Config"]["Labels"]["unknown"] = "synthetic-private-label"
        with self.assertRaises(config.RuntimeContractError) as failure:
            config.assert_runtime_preserved(before, after, config.environment(before))
        data = json.dumps(failure.exception.differences)
        for value in ["synthetic-sensitive-path", "synthetic-sensitive-value", "synthetic-private-label"]:
            self.assertNotIn(value, data)
        self.assertIn("ContainerIDFile", data); self.assertIn("DATABASE_PASSWORD", data)
        self.assertEqual(config.changed_names({}, {"not safe token!": "value"}), {"keys": [], "redactedKeyCount": 1})

    def test_diagnostic_does_not_claim_missing_historical_snapshot(self):
        state, _ = self.state()
        state["php"]["Config"]["Labels"]["com.docker.compose.replace"] = "php-backend-1"
        report = recovery.diagnostic(state)
        self.assertFalse(report["historicalPhpRuntimeComparisonAvailable"])
        self.assertFalse(report["originalFailureCauseProven"])
        self.assertFalse(report["filesystemWrites"])
        self.assertTrue(report["composeReplaceLabelPresent"])
        for value in state["wanted"].values(): self.assertNotIn(value, json.dumps(report))

    def test_default_is_diagnostic_not_recovery_and_never_reads_stdin(self):
        state, image = self.state()
        with patch.object(recovery, "precheck_partial", return_value=state), patch.object(recovery, "resume_worker") as resume, \
                patch.object(recovery.tempfile, "TemporaryDirectory") as temporary, contextlib.redirect_stdout(io.StringIO()) as output:
            code = recovery.entrypoint(["--expected-image", image, "--expected-php-id", "a" * 64, "--expected-worker-id", "b" * 64])
        self.assertEqual(code, 0); resume.assert_not_called(); temporary.assert_not_called()
        self.assertEqual(json.loads(output.getvalue())["result"], "PARTIAL_STATE_VERIFIED")

    def test_invalid_ids_are_rejected_before_network_or_secret_reads(self):
        for php_id, worker_id in [("short", "b" * 64), ("a" * 64, "short"), ("a" * 64, "a" * 64)]:
            with patch.object(config, "command") as command, patch.object(recovery, "persisted_configuration") as secrets, self.assertRaises(RuntimeError):
                recovery.precheck_partial(config.IMAGES[0], php_id, worker_id)
            command.assert_not_called(); secrets.assert_not_called()

    def test_persisted_secret_shape_and_overlay_are_exact_without_output(self):
        state, _ = self.state()
        expected = "".join(key + "=" + value + "\n" for key, value in sorted(state["wanted"].items())).encode()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory); secret = root / "secret.env"; overlay = root / "overlay.yml"
            secret.write_bytes(expected); overlay.write_bytes(config.overlay_text(secret).encode())
            with patch.object(config, "SECRET_DIR", root), patch.object(config, "SECRET_FILE", secret), patch.object(config, "NEW_OVERLAY", overlay), \
                    patch.object(recovery, "private_existing"), contextlib.redirect_stdout(io.StringIO()) as output:
                values, raw, _ = recovery.persisted_configuration()
                self.assertEqual(values, state["wanted"]); self.assertEqual(raw, expected)
                for content in [expected + b"UNREVIEWED=value\n", expected + expected, expected.replace(b"235454", b"other"), expected.rstrip(b"\n")]:
                    secret.write_bytes(content)
                    with self.assertRaises(RuntimeError): recovery.persisted_configuration()
                secret.write_bytes(expected); overlay.write_text("services: unknown", encoding="utf-8")
                with self.assertRaises(RuntimeError): recovery.persisted_configuration()
            self.assertEqual(output.getvalue(), "")

    def test_resume_only_worker_not_php_files_or_other_services(self):
        state, image = self.state(); actions = []; paths = []
        new_live = copy.deepcopy(state["live"]); new_live["Id"] = "f" * 64
        new_live["Config"]["Env"] = state["php"]["Config"]["Env"][:]
        real_temp = tempfile.TemporaryDirectory
        def temporary(**unused):
            result = real_temp(prefix="offline-worker-recovery-"); paths.append(Path(result.name)); return result
        def run(args, **unused):
            actions.append(args)
            if args[:4] == ["docker", "exec", config.PHP, "id"]: return "33"
            raise AssertionError("Unexpected command")
        with patch.object(recovery.tempfile, "TemporaryDirectory", side_effect=temporary), \
                patch.object(config, "compose_with_current_environment", return_value=[]) as compose, \
                patch.object(config, "command", side_effect=run), patch.object(recovery, "verify_partial_unchanged") as recheck, \
                patch.object(config, "replace_live_worker") as replace, \
                patch.object(config, "inspect", side_effect=lambda name: state["php"] if name == config.PHP else new_live), \
                patch.object(config, "source_snapshot", return_value=state["sources"]), \
                patch.object(config, "other_identities", return_value=state["others"]), \
                patch.object(config, "overlay_hashes", return_value=state["overlays"]), \
                patch.object(recovery, "persisted_configuration", return_value=(state["wanted"], state["secret_bytes"], state["overlay_bytes"])):
            evidence = recovery.resume_worker(state, image)
        compose.assert_called_once(); recheck.assert_called_once(); replace.assert_called_once()
        self.assertEqual(replace.call_args.args[0]["live"]["Id"], state["live"]["Id"])
        self.assertFalse(evidence["phpRecreated"]); self.assertFalse(evidence["persistedFilesChanged"])
        self.assertTrue(all(not path.exists() for path in paths))
        self.assertTrue(all(args[0:4] == ["docker", "exec", config.PHP, "id"] for args in actions))
        for value in state["wanted"].values(): self.assertNotIn(value, json.dumps(evidence))

    def test_bad_tmpfs_blocks_before_worker_stop(self):
        state, image = self.state(); state["live"]["HostConfig"]["Tmpfs"]["/tmp"] = "rw,size=1g"
        real_temp = tempfile.TemporaryDirectory
        with patch.object(recovery.tempfile, "TemporaryDirectory", side_effect=lambda **unused: real_temp(prefix="offline-recovery-")), \
                patch.object(config, "compose_with_current_environment"), patch.object(config, "command", return_value="33"), \
                patch.object(config, "replace_live_worker") as replace, self.assertRaises(RuntimeError):
            recovery.resume_worker(state, image)
        replace.assert_not_called()

    def test_bad_delta_cannot_replace_existing_credentials_or_other_env(self):
        state, _ = self.state()
        config.validate_delta(config.environment(state["live"]), config.environment(state["php"]), state["wanted"])
        bad = config.environment(state["php"]); bad["PATH"] = "changed"
        with self.assertRaises(RuntimeError): config.validate_delta(config.environment(state["live"]), bad, state["wanted"])
        with self.assertRaises(RuntimeError): config.validate_delta(config.environment(state["php"]), bad, state["wanted"])

    def test_exception_reports_static_stage_no_secret_text(self):
        config.set_stage("verify_resumed_worker")
        with patch.object(recovery, "main", side_effect=RuntimeError("synthetic-secret-must-not-show")), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(recovery.entrypoint([]), 1)
        report = json.loads(output.getvalue())
        self.assertEqual(report["stage"], "verify_resumed_worker")
        self.assertNotIn("synthetic", output.getvalue())

    def test_source_contract_has_no_configuration_write_or_php_recreate(self):
        source = Path(recovery.__file__).read_text(encoding="utf-8")
        for forbidden in ["persist_exact_file(", "--force-recreate", '"up"', '"docker", "build"', '"docker", "pull"', '"rsync"']:
            self.assertNotIn(forbidden, source)


if __name__ == "__main__":
    unittest.main()

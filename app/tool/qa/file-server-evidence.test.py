"""Offline tests only: never connects to SSH, a database or any account."""

import importlib.util
import json
from pathlib import Path
import subprocess
import unittest


spec = importlib.util.spec_from_file_location(
    "file_server_evidence", Path(__file__).with_name("file-server-evidence.py"),
)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class FileServerEvidenceTests(unittest.TestCase):
    fixture_run = "0123456789abcdef01234567"

    def good_result(self, mode="matrix"):
        return {
            "schema": 1, "fixture_run": self.fixture_run, "mode": mode,
            "test_only": True,
            "database_writes": 0, "scope": "dedicated_a_to_b_server_persistence",
            "recipient_app_rendering_verified": False, "passed": True,
            "samples": [
                {"sample": i + 1, "expected_bytes": size, "persisted_rows": 1,
                 "distinct_client_ids": 1, "distinct_server_ids": 1,
                 "distinct_sequences": 1, "metadata_matches": True,
                 "recipient_not_deleted_or_revoked": True}
                for i, size in enumerate(module.APPROVED_SIZES[mode])
            ],
        }

    def test_valid_exact_run(self):
        self.assertEqual(module.validate_run(self.fixture_run), self.fixture_run)

    def test_only_fixed_modes_are_allowed(self):
        for mode in ("matrix", "offline"):
            self.assertEqual(module.validate_mode(mode), mode)
        for mode in ("", "matrix; delete", "'; drop(); //", "OFFLINE", None, [],
                     {"mode": "offline"}, "offline\n", 1):
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                module.validate_mode(mode)
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                module.mongo_script(self.fixture_run, mode)
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                module.remote_script(self.fixture_run, mode)
            with self.subTest(mode=mode), self.assertRaises(ValueError):
                module.safe_result(self.good_result(), self.fixture_run, mode)

    def test_non_nonce_inputs_are_rejected(self):
        for value in ("../anything", self.fixture_run + "'", "", "A" * 24, "1" * 23,
                      "https://secret.example", None, 1):
            with self.subTest(value=value), self.assertRaises(ValueError):
                module.validate_run(value)

    def test_query_is_bounded_and_read_only(self):
        for mode in module.APPROVED_SIZES:
            query = module.mongo_script(self.fixture_run, mode)
            self.assertIn("{$limit: 129}", query)
            self.assertIn("maxTimeMS: 15000", query)
            self.assertIn("{$unwind: '$msgs'}", query)
            self.assertIn("'msgs.msg.recv_id': receiver", query)
            self.assertIn("'msgs.msg.send_id': sender", query)
            self.assertIn("'msgs.msg.content': {$regex: namePattern}", query)
            for mutation in ("insertOne", "insertMany", "updateOne", "updateMany",
                             "deleteOne", "deleteMany", "drop(", "$out", "$merge"):
                self.assertNotIn(mutation, query)

    def test_generated_remote_python_compiles(self):
        for mode in module.APPROVED_SIZES:
            compile(module.remote_script(self.fixture_run, mode), "<remote>", "exec")

    def test_exact_sanitized_schema_passes(self):
        for mode in module.APPROVED_SIZES:
            expected = self.good_result(mode)
            self.assertEqual(module.safe_result(expected, self.fixture_run, mode),
                             expected)

    def test_offline_mode_cannot_accept_matrix_scope_or_count(self):
        for reported_mode, sample_count in (("matrix", 1), ("offline", 8),
                                            ("offline", 0), ("offline", 2)):
            candidate = self.good_result("offline")
            candidate["mode"] = reported_mode
            candidate["samples"] = candidate["samples"] * sample_count
            with self.subTest(mode=reported_mode, count=sample_count):
                with self.assertRaises(ValueError):
                    module.safe_result(candidate, self.fixture_run, "offline")
        with self.assertRaises(ValueError):
            module.safe_result(self.good_result("offline"), self.fixture_run)

    def test_offline_mode_requires_exact_size_and_nonce(self):
        for size in (129, 1048576, 235521, "235520", True):
            candidate = self.good_result("offline")
            candidate["samples"][0]["expected_bytes"] = size
            with self.subTest(size=size), self.assertRaises(ValueError):
                module.safe_result(candidate, self.fixture_run, "offline")
        candidate = self.good_result("offline")
        candidate["fixture_run"] = "0" * 24
        with self.assertRaises(ValueError):
            module.safe_result(candidate, self.fixture_run, "offline")

    def test_unexpected_remote_data_never_passes(self):
        for mode in module.APPROVED_SIZES:
            for target, key, value in (
                ("root", "token", "secret"), ("root", "user_id", "private"),
                ("sample", "sourceUrl", "https://signed.example"),
                ("sample", "clientMsgID", "private"),
            ):
                candidate = self.good_result(mode)
                if target == "root":
                    candidate[key] = value
                else:
                    candidate["samples"][0][key] = value
                with self.subTest(mode=mode, key=key), self.assertRaises(ValueError):
                    module.safe_result(candidate, self.fixture_run, mode)

    def test_duplicate_or_missing_cannot_claim_pass(self):
        for mode in module.APPROVED_SIZES:
            for count in (0, 2):
                candidate = self.good_result(mode)
                candidate["samples"][0]["persisted_rows"] = count
                with self.subTest(mode=mode, count=count), self.assertRaises(ValueError):
                    module.safe_result(candidate, self.fixture_run, mode)
                candidate["passed"] = False
                self.assertFalse(
                    module.safe_result(candidate, self.fixture_run, mode)["passed"],
                )

    def test_deleted_or_revoked_cannot_claim_pass(self):
        for mode in module.APPROVED_SIZES:
            candidate = self.good_result(mode)
            candidate["samples"][0]["recipient_not_deleted_or_revoked"] = False
            with self.assertRaises(ValueError):
                module.safe_result(candidate, self.fixture_run, mode)

    def test_rendering_and_writes_cannot_be_claimed(self):
        for mode in module.APPROVED_SIZES:
            for key, value in (("recipient_app_rendering_verified", True),
                               ("database_writes", 1), ("test_only", False),
                               ("database_writes", False), ("schema", True),
                               ("scope", "production")):
                candidate = self.good_result(mode)
                candidate[key] = value
                with self.subTest(mode=mode, key=key), self.assertRaises(ValueError):
                    module.safe_result(candidate, self.fixture_run, mode)

    def test_count_and_type_bounds(self):
        for mode in module.APPROVED_SIZES:
            for value in (-1, 129, True, "1", None):
                candidate = self.good_result(mode)
                candidate["samples"][0]["persisted_rows"] = value
                with self.subTest(mode=mode, value=value), self.assertRaises(ValueError):
                    module.safe_result(candidate, self.fixture_run, mode)

    def test_mongo_script_offline_good_and_duplicate_fixtures(self):
        # Execute the actual JS against an in-memory DB double; no Mongo/SSH.
        # This validates the transformation, not actual server persistence.
        harness = r"""
const vm = require('node:vm');
const script = __SCRIPT__;
const run = __RUN__;
const mode = __MODE__;
const sizes = __SIZES__;
for (const duplicate of [false, true]) {
  const rows = sizes.map((size, i) => ({
    content: JSON.stringify({fileName: 'LINKX-FILE-QA-' + run + '-' + (i+1) + '.bin',
      fileSize: size, sourceUrl: 'https://NEVER_EMIT.invalid/?token=NEVER_EMIT'}),
    client: 'NEVER_EMIT_CLIENT_' + i, server: 'NEVER_EMIT_SERVER_' + i,
    seq: i+1, platform: 2, group: '', revoked: null, deleted: []
  }));
  if (duplicate) rows.push({...rows[0], client: 'NEVER_EMIT_DUPLICATE', seq: 10});
  const output = [];
  const database = {
    auth: () => ({ok: 1}),
    getCollection: name => {
      if (name !== 'msg') throw Error('unexpected collection');
      return {aggregate: (pipeline, options) => {
        if (options.maxTimeMS !== 15000 || options.allowDiskUse !== false)
          throw Error('unbounded aggregate');
        const regex = new RegExp(pipeline[2].$match['msgs.msg.content'].$regex);
        if (!rows.every(row => regex.test(row.content)) ||
            regex.test(JSON.stringify({fileName:'LINKX-FILE-QA-' + run + '-10.bin'})) ||
            regex.test(JSON.stringify({fileName:'LINKX-FILE-QA-' + '0'.repeat(24) + '-1.bin'})))
          throw Error('fixture filter mismatch');
        return {toArray: () => rows};
      }};
    }
  };
  vm.runInNewContext(script, {
    db: {getSiblingDB: name => {
      if (!['admin', 'openim_v3'].includes(name)) throw Error('unexpected database');
      return database;
    }},
    process: {env: {MONGO_INITDB_ROOT_USERNAME: 'root',
      MONGO_INITDB_ROOT_PASSWORD: 'NEVER_EMIT_PASSWORD',
      MONGO_INITDB_DATABASE: 'openim_v3'}},
    print: value => output.push(value),
    quit: () => { throw Error('script failed'); }
  });
  if (output.length !== 1 || output[0].includes('NEVER_EMIT')) throw Error('leak');
  const result = JSON.parse(output[0].slice('LINKX_FILE_SERVER_EVIDENCE '.length));
  if (result.mode !== mode || result.samples.length !== sizes.length ||
      result.passed === duplicate || result.samples[0].persisted_rows !== (duplicate ? 2 : 1))
    throw Error('incorrect verdict');
}
process.stdout.write('PASS');
"""
        for mode in module.APPROVED_SIZES:
            code = harness.replace("__SCRIPT__", json.dumps(
                module.mongo_script(self.fixture_run, mode),
            )).replace("__RUN__", json.dumps(self.fixture_run)).replace(
                "__MODE__", json.dumps(mode),
            ).replace("__SIZES__", json.dumps(module.APPROVED_SIZES[mode]))
            result = subprocess.run(
                ["node", "-"], input=code, text=True, capture_output=True, timeout=10,
            )
            with self.subTest(mode=mode):
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, "PASS")


if __name__ == "__main__":
    unittest.main()

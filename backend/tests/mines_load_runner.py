import concurrent.futures
import json
import math
import os
import random
import subprocess
import time
import urllib.error
import urllib.request
from collections import Counter


KEY = os.environ["MINE_LOAD_KEY"]
CONTAINER = "imhb-mines-load"
ENDPOINT = "http://127.0.0.1:15882/index.php"
RETRIES, BACKOFF = (7, (.035, .14)) if os.getenv("MINE_LOAD_EAGER") == "1" else (3, (.15, .37))


def command(*arguments):
    return json.loads(subprocess.check_output(
        ["sudo", "docker", "exec", CONTAINER, "php", "/var/www/html/public/index.php", *arguments],
        text=True,
    ))


def request(packet, user, fault):
    payload = json.dumps(dict(packet=packet, user=user, fault=fault)).encode()
    start = time.monotonic()
    busy = 0
    for attempt in range(RETRIES):
        req = urllib.request.Request(ENDPOINT, payload, {
            "Content-Type": "application/json", "X-Mine-Load-Key": KEY,
        })
        try:
            with urllib.request.urlopen(req, timeout=20) as response:
                data = json.load(response)
        except (urllib.error.URLError, ValueError, TimeoutError) as error:
            data = {"code": 500, "message": type(error).__name__}
        if data["code"] != 429:
            break
        busy += 1
        if attempt+1 < RETRIES:
            time.sleep(random.uniform(*BACKOFF))
    return data, busy, 1000 * (time.monotonic() - start)


def percentile(values, p):
    return round(sorted(values)[math.ceil(len(values) * p) - 1], 1)


def round_trip(mode, clients, fault=""):
    fixture = command("setup", mode, str(clients))
    start = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=clients) as pool:
        tasks = [pool.submit(
            request,
            fixture["packets"][i % len(fixture["packets"])],
            fixture["users"][i % len(fixture["users"])],
            fault,
        ) for i in range(clients)]
        results = [task.result() for task in tasks]
    seconds = time.monotonic() - start
    counts = Counter(str(data["code"]) for data, _, _ in results)
    recovery_requests = 0
    if fault in ("redis", "openim") and counts.get("0", 0) < 7:
        for i, (data, _, _) in enumerate(results):
            if data["code"] == 0:
                continue
            recovery_requests += 1
            reply, _, _ = request(fixture["packets"][0], fixture["users"][i], "")
            if reply.get("claimed") == 7:
                break
    if mode == "expiry":
        for i, (data, _, _) in enumerate(results):
            if data["code"] != 429:
                continue
            post_expiry, _, _ = request(fixture["packets"][0], fixture["users"][i], "")
            assert post_expiry["code"] == 1001
    audit = command("audit", json.dumps(fixture))
    reasons = Counter(data.get("message", "") for data, _, _ in results if data["code"] != 0)
    latency = [ms for _, _, ms in results]
    recovered = sum(data["code"] != 429 and n > 0 for data, n, _ in results)
    expected = {"burst": 7, "duplicate": 1, "cross": 1, "expiry": 0}[mode]
    entry = dict(mode=mode, clients=clients, fault=fault, seconds=round(seconds, 2),
                 p50_ms=percentile(latency, .50), p95_ms=percentile(latency, .95),
                 p99_ms=percentile(latency, .99), replies=counts, reasons=reasons,
                 first_busy=sum(n > 0 for _, n, _ in results),
                 busy_attempts=sum(n for _, n, _ in results), recovered_after_busy=recovered,
                 post_fault_requests=recovery_requests, **audit)
    print(json.dumps(entry, ensure_ascii=False), flush=True)
    assert counts.get("500", 0) == 0, entry
    assert audit["claims"] == expected and audit["mismatches"] == 0, entry
    if mode == "duplicate":
        assert counts.get("0", 0) == clients, entry
    if mode == "expiry":
        assert counts.get("1001", 0) + counts.get("429", 0) == clients and audit["refunds"] == 1, entry


if __name__ == "__main__":
    for level in (50, 100, 200):
        round_trip("burst", level)
        round_trip("duplicate", level)
        round_trip("cross", level)
    round_trip("burst", 50, "redis")
    round_trip("burst", 50, "openim")
    round_trip("expiry", 50, "expiry")

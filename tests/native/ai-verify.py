"""Offline validation of AI installation, error classification and local inference."""
import hashlib
import json
from pathlib import Path
import sys

BASELINE = "34f85927b79b1ebe290a9a6d3213422a368f89f94505da9c54dbdfaf7f5eead2"
MODEL = "f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43"


def check(record, digest):
    failures = []

    def check_that(ok, name):
        if not ok:
            failures.append(name)

    check_that(record.get("complete") is True and record.get("stage") == "complete",
               f"stopped in {record.get('stage')}, {record.get('errorType')} line {record.get('line')}")
    check_that(record.get("baseline", "").lower() == BASELINE, "1.6.1 baseline mismatch")
    check_that(record.get("build", "").lower() == digest != BASELINE, "candidate mismatch")
    for key in ("chineseAndSpaces", "restricted", "scriptRejected", "previousIntact",
                "badModelUnpublished", "badRuntimeUnpublished", "runtimeVerified", "modelVerified"):
        check_that(record.get(key) is True, key)
    trials = record.get("trials", {})
    expected = {
        "legacy": 1, "online": 0, "inference": 0, "runtimeNetwork": 12, "modelNetwork": 15,
        "badRuntime": 13, "badModel": 16, "repair": 0, "offlineInference": 0, "repeat": 0,
    }
    for name, code in expected.items():
        t = trials.get(name)
        if not t:
            failures.append(f"{name} not captured")
            continue
        check_that(t.get("proxyBlocked") is (name not in ("legacy", "online")), f"{name} proxy isolation")
        check_that(t.get("iniUnchanged") is True, f"{name} configuration changed")
        check_that(t.get("exit") == code, f"{name} returned {t.get('exit')}, expected {code}")
        check_that(isinstance(t.get("ms"), int) and t["ms"] > 0, f"{name} duration")
        if name == "legacy":
            continue
        if name in ("inference", "offlineInference"):
            result = t.get("text", "")
            check_that("优化" in result and "问题" in result and "我觉得我觉得" not in result
                       and 12 <= len(result) <= 40, f"{name} Chinese polish output")
            continue
        lines = t.get("log", [])
        check_that(f"exit={code}" in lines, f"{name} diagnostic code")
        if code != 0:
            continue
        check_that(t.get("missing") == [], f"{name} incomplete runtime")
        check_that(t.get("model", "").lower() == MODEL, f"{name} model digest")
        if name == "repeat":
            check_that("ready=existing" in lines, "existing installation not reused")
            check_that(not any("source=online" in line for line in lines), "repeat went online")
            continue
        check_that("tar=0 os=0" in lines, f"{name} archive extraction")
        if name == "online":
            complete = sum(line in ("curl=0 http=200 os=0", "curl=0 http=206 os=0") for line in lines)
            check_that(complete >= 2, "successful HTTP transfers missing")
        for part in ("runtime", "model"):
            check_that(f"verified={part}" in lines, f"{name} verification of {part}")
            if name == "online":
                start = 65536 if record.get(part + "Cached") else 0
                check_that(f"source=online asset={part} resume={start}" in lines,
                           f"{name} {part} source and offset")
            else:
                check_that(f"source=offline asset={part}" in lines, f"{name} local {part}")
        if name == "repair":
            check_that("backup=1" in lines, "backup not made")
            check_that(not any("source=online" in line for line in lines), "offline went online")
    return failures


def main(directory, binary):
    r = json.loads((directory / "ai-install.json").read_text(encoding="utf-8-sig"))
    failures = check(r, hashlib.sha256(binary.read_bytes()).hexdigest())
    for label, trial in r.get("trials", {}).items():
        print(label, "exit", trial.get("exit"), "ms", trial.get("ms"), trial.get("text", ""))
    if failures:
        for issue in failures:
            print("FAIL", issue)
        return 1
    print("PASS Restricted policy reproduction, verified download, repair, offline inference and errors")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2])))
    except (IndexError, OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        raise SystemExit("FAIL incomplete AI evidence: " + str(exc))

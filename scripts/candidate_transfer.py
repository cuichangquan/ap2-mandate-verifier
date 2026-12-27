"""Transfer the single small candidate using bounded workflow outputs, not artifacts."""
import base64
import hashlib
import json
import os
import re
import sys
from pathlib import Path

MAX_BYTES = 300_000  # 400k base64 characters: below the 1 MB UTF-16 job output cap.
CHUNK = 25_000       # below individual Windows environment variable size limit.
COUNT = 16


def check_wire(data, expected_sha, expected_size):
    if not re.fullmatch(r"[0-9a-f]{64}", expected_sha):
        raise ValueError("invalid or missing candidate SHA")
    if not 0 < expected_size <= MAX_BYTES:
        raise ValueError("candidate size outside allowed bound")
    if len(data) != expected_size or hashlib.sha256(data).hexdigest() != expected_sha:
        raise ValueError("candidate archive identity mismatch")


def pack(path):
    if not 0 < path.stat().st_size <= MAX_BYTES:
        raise ValueError("candidate size outside allowed bound")
    data = path.read_bytes()
    sha = hashlib.sha256(data).hexdigest()
    check_wire(data, sha, len(data))
    wire = base64.b64encode(data).decode("ascii")
    parts = [wire[i:i + CHUNK] for i in range(0, len(wire), CHUNK)]
    if len(parts) > COUNT:
        raise ValueError("candidate output capacity")
    parts.extend([""] * (COUNT - len(parts)))
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        out.write(f"candidate_sha={sha}\ncandidate_bytes={len(data)}\n")
        out.write("candidate_parts=" + json.dumps(parts, separators=(",", ":")) + "\n")
    print(f"Candidate packed: sha256={sha} bytes={len(data)}")


def receive(directory, start):
    if start not in range(0, COUNT, 2):
        raise ValueError("invalid candidate chunk group")
    directory.mkdir(exist_ok=True)
    for i in range(start, start + 2):
        part = os.environ[f"AP2_CANDIDATE_PART_{i:02}"]
        if len(part) > CHUNK or not re.fullmatch(r"[A-Za-z0-9+/=]*", part):
            raise ValueError("invalid candidate chunk")
        # Each step carries only two chunks: even macOS argv+env is bounded.
        with (directory / f"part-{i:02}").open("x", encoding="ascii") as output:
            output.write(part)


def restore(path, directory, export=False):
    if {file.name for file in directory.iterdir()} != {f"part-{i:02}" for i in range(COUNT)}:
        raise ValueError("missing or unexpected candidate chunk files")
    parts = [(directory / f"part-{i:02}").read_text(encoding="ascii") for i in range(COUNT)]
    if any(len(part) > CHUNK for part in parts):
        raise ValueError("candidate chunk size")
    wire = "".join(parts)
    data = base64.b64decode(wire, validate=True)
    if base64.b64encode(data).decode("ascii") != wire:
        raise ValueError("noncanonical candidate encoding")
    sha = os.environ["AP2_CANDIDATE_SHA"]
    size_text = os.environ["AP2_CANDIDATE_BYTES"]
    if not re.fullmatch(r"[1-9][0-9]{0,5}", size_text):
        raise ValueError("invalid or missing candidate size")
    check_wire(data, sha, int(size_text))
    with path.open("xb") as output:
        output.write(data)
    print(f"Candidate restored: sha256={sha} bytes={len(data)}")
    if export:
        head = os.environ["AP2_CANDIDATE_HEAD"]
        tree = os.environ["AP2_CANDIDATE_TREE"]
        epoch = os.environ["AP2_CANDIDATE_EPOCH"]
        if not all(re.fullmatch(r"[0-9a-f]{40}", s) for s in (head, tree)) or not epoch.isdecimal():
            raise ValueError("candidate provenance")
        print(f"AP2_RELEASE_CANDIDATE source={head} tree={tree} epoch={epoch} sha256={sha} bytes={len(data)}")
        print("AP2_RELEASE_B64_BEGIN")
        for i in range(0, len(wire), 1024):
            print("AP2_RELEASE_B64 " + wire[i:i + 1024])
        print("AP2_RELEASE_B64_END")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise ValueError("expected mode and candidate path")
    mode, path = sys.argv[1], Path(sys.argv[2])
    if mode == "pack" and len(sys.argv) == 3:
        pack(path)
    elif mode == "receive" and len(sys.argv) == 4:
        receive(path, int(sys.argv[3]))
    elif mode in ("restore", "export") and len(sys.argv) == 4:
        restore(path, Path(sys.argv[3]), export=mode == "export")
    else:
        raise ValueError("unsupported candidate transfer mode or arguments")

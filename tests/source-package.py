"""Independently check every archived regular file against the exact Git tree."""
import hashlib
import io
import json
import pathlib
import subprocess
import sys
import tarfile

def git(*args):
    return subprocess.check_output(["git", *args])

def blob_hash(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def expected(commit):
    rows = {}
    for entry in git("ls-tree", "-rz", commit).split(b"\0"):
        if not entry:
            continue
        meta, path = entry.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        if kind != "blob" or mode not in ("100644", "100755"):
            raise ValueError("unsupported tracked object")
        rows["lilt/" + path.decode()] = (mode, oid)
    return rows

def check(archive, rows):
    seen = {}
    with tarfile.open(fileobj=archive, mode="r:*") as tar:
        for member in tar:
            name = member.name
            if member.isdir():
                continue
            if not member.isfile() or name in seen or name not in rows:
                raise ValueError("unexpected archive member: " + name)
            data = tar.extractfile(member).read()
            mode, oid = rows[name]
            if (member.mode & 0o777) != int(mode[-3:], 8) or blob_hash(data) != oid:
                raise ValueError("archive content or mode mismatch: " + name)
            seen[name] = hashlib.sha256(data).hexdigest()
    if seen.keys() != rows.keys():
        raise ValueError("missing tracked files")
    return dict(sorted(seen.items()))

def negative_controls():
    # Mutate a tiny archive against a known two-file tree, not the actual output.
    good = b"hello\n"
    sample = {"lilt/a": ("100644", blob_hash(good)), "lilt/b": ("100755", blob_hash(good))}
    for variant in ("valid", "content", "mode", "extra", "missing", "duplicate"):
        buffer = io.BytesIO()
        names = ["lilt/a", "lilt/b"]
        if variant == "extra":
            names.append("lilt/extra")
        elif variant == "missing":
            names.pop()
        elif variant == "duplicate":
            names.append("lilt/a")
        with tarfile.open(fileobj=buffer, mode="w") as tar:
            for name in names:
                data = b"wrong" if variant == "content" and name == "lilt/a" else good
                info = tarfile.TarInfo(name)
                info.mode = 0o755 if name == "lilt/b" and variant != "mode" else 0o644
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        buffer.seek(0)
        try:
            check(buffer, sample)
        except ValueError:
            if variant == "valid":
                raise
        else:
            if variant != "valid":
                raise AssertionError("accepted " + variant)
    print("Source archive negative controls: content, mode, extra, missing, duplicate rejected.", file=sys.stderr)

if __name__ == "__main__":
    commit, archive = sys.argv[1:]
    rows = expected(commit)
    negative_controls()
    with open(archive, "rb") as stream:
        files = check(stream, rows)
    print(json.dumps({"commit": commit, "tree": git("rev-parse", commit + "^{tree}").decode().strip(),
                      "archive_sha256": hashlib.sha256(pathlib.Path(archive).read_bytes()).hexdigest(),
                      "files": files}, sort_keys=True))

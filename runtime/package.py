"""Makes one ZIP for each backend from our server and the graphics libraries of the official release.

    package.py RUNTIME SERVER OFFICIAL OUT

RUNTIME is the name of our runtime, it starts with the tag of the official release. SERVER is the folder with the files of the
server job. OFFICIAL has the official ZIPs, download.sh checked them. A ZIP has all files side by side, as the official ones do;
`cpu` is the server alone. The same files give the same ZIP. OUT gets the ZIPs and SHA256SUMS.txt.
"""
import hashlib
import pathlib
import sys
import zipfile

HERE = pathlib.Path(__file__).parent

# Exactly these files, so that nothing reaches a player that nobody looked at, and no processor loses its variant.
PROCESSORS = ["alderlake", "cannonlake", "cascadelake", "cooperlake", "haswell", "icelake", "ivybridge", "piledriver",
              "sandybridge", "sapphirerapids", "skylakex", "sse42", "x64", "zen4"]
SERVER = {"llama-server.exe", "llama-server-impl.dll", "llama.dll", "llama-common.dll", "mtmd.dll", "ggml.dll", "ggml-base.dll", "libomp.dll",
          *(f"ggml-cpu-{name}.dll" for name in PROCESSORS),
          "LICENSE", "LICENSE-cpp-httplib", "LICENSE-jsonhpp", "LICENSE-LLVM-OpenMP", "LICENSE-rotate-bits", "LICENSE-sha256", "LICENSE-xxhash"}
NOTICES = [HERE / "NOTICE.txt", HERE / "licenses/LICENSE-llamafile", HERE / "licenses/LICENSE-YaRN"]
# The library of the official ZIP, and the licences of what only that library contains.
BACKENDS = {"cpu": (None, []),
            "vulkan": ("ggml-vulkan.dll", []),
            "cuda-12.4": ("ggml-cuda.dll", [HERE / "licenses/LICENSE-CCCL"]),
            "cuda-13.5": ("ggml-cuda.dll", [HERE / "licenses/LICENSE-CCCL"])}


def package(runtime, server, official, out):
    tag = runtime.partition("-")[0]
    found = {path.name for path in server.iterdir()}
    if found != SERVER:
        raise SystemExit(f"{server}: missing {sorted(SERVER - found)}, not expected {sorted(found - SERVER)}.")
    out.mkdir(parents=True)
    sums = []
    for backend, (library, licences) in BACKENDS.items():
        content = {path.name: path.read_bytes() for path in [*server.iterdir(), *NOTICES, *licences]}
        if library:
            with zipfile.ZipFile(official / f"llama-{tag}-bin-win-{backend}-x64.zip") as archive:
                content[library] = archive.read(library)
        target = out / f"llama-{runtime}-bin-win-{backend}-x64.zip"
        with zipfile.ZipFile(target, "x") as archive:
            for name in sorted(content):
                entry = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))  # the time of the build would make every ZIP different
                entry.external_attr = 0o644 << 16
                archive.writestr(entry, content[name], zipfile.ZIP_DEFLATED, 9)
        sums.append(f"{hashlib.sha256(target.read_bytes()).hexdigest()}  {target.name}\n")
        print(f"{target.stat().st_size:12,}  {target.name}")
    (out / "SHA256SUMS.txt").write_text("".join(sums), encoding="ascii", newline="\n")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    package(sys.argv[1], *map(pathlib.Path, sys.argv[2:]))

"""Supply a simulated terms receipt only to a test's own host data directory."""

from hashlib import sha256
import os
from pathlib import Path
import shutil


def app_command(path, dotnet=None):
    """Run a packaged DLL with the fixture runtime, or run a historical EXE."""
    path = Path(path).resolve()
    if path.suffix.lower() != ".dll":
        return [str(path)]
    portable = Path(__file__).resolve().parents[2] / "out/dotnet/dotnet.exe"
    runtime = dotnet or os.environ.get("DIRECTOR_TEST_DOTNET") or (
        portable if portable.is_file() else shutil.which("dotnet"))
    if not runtime:
        raise RuntimeError("Set DIRECTOR_TEST_DOTNET to the test runtime.")
    args = [str(runtime), str(path)]
    if path.name == "EnemyDirector.Host.dll":
        args.append("--accept-project-notice")
    return args


def installed_host(slot):
    dll = slot / "EnemyDirector.Host.dll"
    return dll if dll.is_file() else slot / "EnemyDirector.Host.exe"


def seed_runtime_fixture(host, data):
    package_terms = Path(host).resolve().with_name(".NET-LICENSE.txt")
    if package_terms.is_file():
        data = Path(data)
        data.mkdir(parents=True, exist_ok=True)
        (data / "accepted-dotnet-license.sha256").write_text(
            sha256(package_terms.read_bytes()).hexdigest(), encoding="ascii")

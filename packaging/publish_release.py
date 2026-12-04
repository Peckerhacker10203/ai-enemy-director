"""Publish the two verified downloads from a versioned main commit to GitHub."""

import json
from hashlib import sha256
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


def require(condition, message):
    if not condition:
        raise ValueError(message)


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def version_number(tag):
    if re.fullmatch(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", tag):
        return tuple(map(int, tag[1:].split(".")))
    return None


def notes(repo, version, changelog):
    sections = re.split(r"(?m)^-{10,}\s*$", changelog)
    entries = [s.strip().splitlines() for s in sections if s.strip()]
    matching = [lines for lines in entries if lines[0] == f"Version: {version}"]
    require(len(matching) == 1, "Expected one changelog entry for this version")
    # Each Factorio changelog category ("  Bugfixes:") becomes a heading over its items.
    categories = []
    for line in matching[0][1:]:
        category = re.fullmatch(r"  ([^\s:][^:]*):", line.rstrip())
        if category:
            categories.append((category[1], []))
        elif line.lstrip().startswith("- "):
            require(categories, "Every changelog item must follow a category")
            categories[-1][1].append(line.strip())
        elif re.match(r" {6}\S", line) and categories and categories[-1][1]:
            # A long item goes on in lines that are aligned under its text.
            categories[-1][1][-1] += " " + line.strip()
    require(categories, "Release notes must contain at least one changelog item")
    require(all(items for _, items in categories), "Every changelog category must contain an item")
    changes = "\n\n".join(f"### {name}\n\n" + "\n".join(items) for name, items in categories)
    base = f"https://github.com/{repo}/releases/download/v{version}"
    downloads = (
        f"**Joining a game on Windows or Linux?** Download the [game mod ZIP]({base}/factorio-enemy-director_{version}.zip).\n\n"
        f"**Hosting or playing solo on Windows x64?** Extract the [Windows host ZIP]({base}/factorio-enemy-director-host_{version}.zip) "
        "and run `Start.cmd` with Factorio closed. It includes the matching game mod.\n\n"
        f"[SHA256SUMS.txt]({base}/SHA256SUMS.txt) lists the SHA-256 checksums for both downloads."
    )
    return changes + "\n\n" + downloads + "\n"


def download(url):
    # Newly published assets and the Latest endpoint may take a few seconds to propagate.
    request = Request(url, headers={"User-Agent": "enemy-director-release-verification", "Cache-Control": "no-cache"})
    for attempt in range(4):
        try:
            with urlopen(request, timeout=45) as response:
                return response.read()
        except (HTTPError, URLError):
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def tag_commit(repo, tag):
    ref = f"refs/tags/{tag}"
    listing = subprocess.check_output(
        ["git", "ls-remote", f"https://github.com/{repo}.git", ref, ref + "^{}"], text=True
    )
    refs = {name: sha for sha, name in (line.split() for line in listing.splitlines())}
    return refs.get(ref + "^{}", refs.get(ref))


def all_releases(endpoint):
    pages = json.loads(gh("api", "--paginate", "--slurp", f"{endpoint}/releases?per_page=100"))
    return [release for page in pages for release in page]


def verify_draft_asset(asset, file):
    digest = "sha256:" + sha256(file.read_bytes()).hexdigest()
    require(asset.get("state") == "uploaded" and asset.get("digest") == digest
            and asset.get("size") == file.stat().st_size, f"Conflicting draft asset: {file.name}")


def publish(repo, sha, version, directory, changelog, *, series="2.1", minimum="2.1.25",
            display_name="AI Enemy Director"):
    tag = "v" + version
    number = version_number(tag)
    require(number and re.fullmatch(r"[0-9a-f]{40}", sha), "Invalid release version or commit")
    directory = Path(directory)
    names = {f"factorio-enemy-director_{version}.zip", f"factorio-enemy-director-host_{version}.zip", "SHA256SUMS.txt"}
    require({p.name for p in directory.iterdir()} == names, "Expected exactly two ZIPs and SHA256SUMS.txt")
    files = [directory / name for name in sorted(names)]
    hashes = sorted(f"{sha256(f.read_bytes()).hexdigest()}  {f.name}" for f in files if f.suffix == ".zip")
    require(sorted((directory / "SHA256SUMS.txt").read_text(encoding="utf-8-sig").splitlines()) == hashes,
            "Transferred packages do not match SHA256SUMS.txt")
    require(series in ("2.0", "2.1") and re.fullmatch(re.escape(series) + r"\.\d+", minimum),
            "Invalid Factorio series or minimum")
    track = f"Factorio {minimum}" + (" (Legacy)" if series == "2.0" else "")
    description = f"For **{track}** and later patches in the {series} series.\n\n" + notes(repo, version, changelog)
    endpoint = f"repos/{repo}"
    releases = all_releases(endpoint)
    matching = [release for release in releases if release["tag_name"] == tag]
    require(len(matching) <= 1, f"Multiple releases already use {tag}")
    existing = matching[0] if matching else None
    if existing:
        require(not existing["prerelease"], f"{tag} already identifies a prerelease")
        remote_names = {asset["name"] for asset in existing["assets"]}
        require(remote_names <= names, f"Unexpected existing assets on {tag}")
        if not existing["draft"]:
            require(remote_names == names, f"Missing public assets on {tag}")
    latest = series == "2.1" and not any(
        version_number(r["tag_name"]) > number
        for r in releases if not r["draft"] and not r["prerelease"] and version_number(r["tag_name"])
    )
    target = tag_commit(repo, tag)
    require(target in (None, sha), f"Tag {tag} points to another commit")
    if target is None:
        require(existing is None, f"Existing release {tag} has no public tag; review its target before retrying")
        gh("api", "--method", "POST", f"{endpoint}/git/refs", "-f", f"ref=refs/tags/{tag}", "-f", f"sha={sha}")
    if existing is None:
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "release-notes.md"
            path.write_text(description, encoding="utf-8")
            gh("release", "create", tag, "--repo", repo, "--draft", "--verify-tag", "--title",
               f"{display_name} {version} — {track}", "--notes-file", str(path))
    if existing is None or existing["draft"]:
        # A rerun reuses complete draft uploads. Never replace an existing asset.
        uploaded = {asset["name"]: asset for asset in existing["assets"]} if existing else {}
        missing = []
        for file in files:
            asset = uploaded.get(file.name)
            if asset is None:
                missing.append(str(file))
            else:
                verify_draft_asset(asset, file)
        if missing:
            gh("release", "upload", tag, "--repo", repo, *missing)
        drafts = [r for r in all_releases(endpoint) if r["tag_name"] == tag and r["draft"]]
        require(len(drafts) == 1, "Expected exactly one draft before publication")
        uploaded = {asset["name"]: asset for asset in drafts[0]["assets"]}
        require(uploaded.keys() == names, "Draft asset inventory differs from the verified downloads")
        for file in files:
            verify_draft_asset(uploaded[file.name], file)
        gh("release", "edit", tag, "--repo", repo, "--draft=false", "--latest=" + str(latest).lower())

    require(tag_commit(repo, tag) == sha, "Published tag differs from the merge commit")
    base = f"https://github.com/{repo}/releases/download/{tag}"
    for file in files:
        require(download(f"{base}/{file.name}") == file.read_bytes(), f"Public download differs: {file.name}")
    if latest:
        for attempt in range(4):
            public = json.loads(download(f"https://api.github.com/{endpoint}/releases/latest"))
            if public["tag_name"] == tag or attempt == 3:
                break
            time.sleep(2 ** attempt)
        require(public["tag_name"] == tag, "Public Latest release does not match the version")
    print(f"Verified https://github.com/{repo}/releases/tag/{tag} at {sha}")


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--factorio-series", choices=["2.0", "2.1"], required=True)
    series = parser.parse_args().factorio_series
    root = Path(__file__).resolve().parents[1]
    target = json.loads((root / "packaging" / f"Factorio-{series}.json").read_bytes())
    minimum, = [dep.removeprefix("base >= ") for dep in target["dependencies"] if dep.startswith("base >= ")]
    publish(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"], target["version"],
            root / "out/downloads" / series, (root / "mod/changelog.txt").read_text(encoding="utf-8"),
            series=series, minimum=minimum, display_name=json.loads((root/"mod/info.json").read_bytes())["title"])

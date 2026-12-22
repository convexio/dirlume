#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Exercise inspection/classification on owned fixtures. Never mutates host caches."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", default=".build/app/out/Products/Release/dirlume-cli")
    args = parser.parse_args()
    binary = str(Path(args.binary).resolve())
    checks = 0

    def check(condition, message):
        nonlocal checks
        assert condition, message
        checks += 1

    def run(*arguments, success=True, environment=None, document=False):
        result = subprocess.run([binary, *map(str, arguments)], capture_output=True, text=True, timeout=30,
                                env=None if environment is None else dict(os.environ, **environment))
        check((result.returncode == 0) == success, result.stderr or result.stdout)
        if success:
            if document:
                return json.loads(result.stdout)
            return [json.loads(line) for line in result.stdout.splitlines()]
        return result

    with tempfile.TemporaryDirectory(prefix="Dirlume-CLI-", dir="/private/tmp") as directory:
        root = Path(directory)

        def file(path, content="fixture"):
            destination = root / path
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_text(content)
            return destination

        file("project/package.json", "{}")
        file("project/node_modules/.package-lock.json", "{}")
        tag = "Signature: 8a477f597d28d172789f06886806bc55"
        file("tagged/CACHEDIR.TAG", tag)  # No newline required by the tag specification.
        file("malformed/CACHEDIR.TAG", " " + tag)
        (root / "linked").mkdir()
        (root / "linked/CACHEDIR.TAG").symlink_to(root / "tagged/CACHEDIR.TAG")
        file("chrome/Cache_Data/index")
        before = sorted(str(p.relative_to(root)) for p in root.rglob("*"))
        results = run("inspect", root / "project/node_modules", root / "tagged", root / "malformed", root / "linked")
        check(len(results) == 4, "inspect must emit one JSON line per named path")
        check([c["id"] for c in results[0]["classifications"]] == ["js.dependencies"], "nearest project")
        check(results[1]["status"] == "declared-cache" and not results[1]["classifications"], "tag is not ownership")
        check(results[2]["cacheTag"] == results[3]["cacheTag"] == "missing-or-unverified", "bad and linked tags")
        check(all(r["locationRole"] == "temporary-location" for r in results), "system temp location")
        check(all("indexedAllocatedTotal" not in r for r in results), "inspect does not measure recursive sizes")
        check(all(r["reviewRequired"] for r in results), "evidence never authorizes cleanup")
        check(before == sorted(str(p.relative_to(root)) for p in root.rglob("*")), "inspect must not write")
        binding = "app.chrome.cache=" + str(root / "chrome")
        result = run("inspect", "--bind-cache", binding, root / "chrome")[0]
        check([c["id"] for c in result["classifications"]] == ["app.chrome.cache"], "exact role binding")
        result = run("inspect", root / "chrome")[0]
        check(not result["classifications"], "no inferred global owner")
        result = run("inspect", "--bind-cache", binding, root)[0]
        check(not result["classifications"], "binding does not classify ancestor")
        for invalid in ["unknown=/private/tmp", "js.dependencies=/private/tmp", "npm.download=relative"]:
            run("inspect", "--bind-cache", invalid, root, success=False)
        run("inspect", "--bind-cache", success=False)
        run("inspect", root / "missing", success=False)

        download = file("brew-cache/downloads/" + "a" * 64 + "--package.tar.gz")
        environment = {"HOMEBREW_CACHE": str(root / "brew-cache")}
        result = run("inspect", download.parent, environment=environment)[0]
        check([c["id"] for c in result["classifications"]] == ["homebrew.downloads"], "automatic configured Homebrew role")
        result = run("inspect", "--no-discovery", download.parent, environment=environment)[0]
        check(not result["classifications"], "discovery opt out")
        result = run("inspect", root / "brew-cache", environment=environment)[0]
        check(not result["classifications"], "never classify whole Homebrew cache")
        executable = file("owned-brew", "#!/bin/sh\n/usr/bin/printf '%s\\n' \"$@\" \"$HOMEBREW_NO_AUTOREMOVE\"\n")
        executable.chmod(0o700)
        # Preview is a single ordinary JSON document; inspect/classify use JSON lines.
        result = subprocess.run([binary, "brew-cleanup-preview", "--brew", str(executable), "--cache", str(root / "brew-cache")],
                                capture_output=True, text=True, timeout=30, check=True)
        preview = json.loads(result.stdout)
        check(preview["complete"] and preview["stdout"] == "cleanup\n--dry-run\n1\n", "CLI only invokes dry-run with autoremoval disabled")
        run("brew-cleanup-preview", "--brew", executable, "--cache", root / "brew-cache", "--prune=all", success=False)

        file("maven/org/example/local/1/local.pom", "<project><modelVersion>4.0.0</modelVersion></project>")
        result = run("inspect", "--bind-cache", "maven.repository=" + str(root / "maven"), root / "maven")[0]
        check(result["classifications"][0]["category"] == "application_state" and not result["cleanupCandidate"], "Maven mixed state is not a cleanup candidate")
        file("go-mod/cache/download/example.com/lib/@v/v1.mod", "module example.com/lib\n")
        result = run("inspect", root / "go-mod/cache/download", environment={"GOMODCACHE": str(root / "go-mod")})[0]
        check([c["id"] for c in result["classifications"]] == ["go.modules"], "configured Go module cache")
        file("gradle/caches/modules-2/files-2.1/org.example/lib/1/hash/lib.pom", "<project></project>")
        environment = {"GRADLE_USER_HOME": str(root / "gradle")}
        result = run("inspect", root / "gradle/caches/modules-2/files-2.1", environment=environment)[0]
        check([c["id"] for c in result["classifications"]] == ["gradle.downloads"], "narrow Gradle download role")
        result = run("inspect", root / "gradle", environment=environment)[0]
        check(not result["classifications"], "Gradle home is not classified as downloaded artifacts")

        uv = root / "uv's shared cache"
        file(uv / "CACHEDIR.TAG", tag)
        file(uv / ".lock", "")
        (uv / "archive-v0").mkdir()
        (uv / "wheels-v7/pypi").mkdir(parents=True)
        environment = {"UV_CACHE_DIR": str(uv)}
        result = run("inspect", uv, environment=environment)[0]
        check([c["id"] for c in result["classifications"]] == ["uv.cache"], "configured uv cache")
        check(result["toolManaged"] and not result["cleanupCandidate"], "uv stays outside generic cleanup")
        check(result["maintenanceCommands"] == ["uv --cache-dir '" + str(uv).replace("'", "'\\''") + "' cache prune"], "inert shell-quoted maintenance guidance")
        check(not result["diagnostics"], "recognized managed cache needs no failed-alternative diagnostics")
        result = run("inspect", "--no-discovery", uv, environment=environment)[0]
        check(not result["classifications"] and result["diagnostics"], "no discovery means no uv owner inference")
        result = run("inspect", "--no-discovery", "--bind-cache", "uv.cache=" + str(uv), uv)[0]
        check(result["toolManaged"], "explicit managed-cache role works without discovery")
        (uv / ".lock").unlink()
        result = run("inspect", uv, environment=environment)[0]
        check(not result["toolManaged"] and result["diagnostics"][0]["code"] == "managed_signature_unconfirmed", "incomplete uv layout is unresolved")

        playwright = root / "browser store"
        (playwright / ".links").mkdir(parents=True)
        file(playwright / "chromium-1234/INSTALLATION_COMPLETE", "")
        browser = file(playwright / "chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing", "")
        header = bytearray(32)
        header[:8] = bytes.fromhex("cffaedfe0c000001")
        header[12] = 2
        browser.write_bytes(header)
        browser.chmod(0o700)  # Format fixture; never executed.
        environment = {"PLAYWRIGHT_BROWSERS_PATH": str(playwright)}
        result = run("inspect", playwright, environment=environment)[0]
        check([c["id"] for c in result["classifications"]] == ["playwright.browsers"], "configured completed Chromium registry")
        check(result["toolManaged"] and not result["cleanupCandidate"], "browser store requires owner maintenance")
        check(result["maintenanceCommands"] == ["PLAYWRIGHT_BROWSERS_PATH='" + str(playwright) + "' playwright install --list"], "browser guidance only inventories installed clients")
        result = run("inspect", playwright, environment={"PLAYWRIGHT_BROWSERS_PATH": "0"})[0]
        check(not result["toolManaged"], "hermetic browser mode is not resolved against cwd")
        browser.write_text("renamed text is not a browser executable")
        result = run("inspect", playwright, environment=environment)[0]
        check(result["diagnostics"][0]["code"] == "managed_signature_unconfirmed", "renamed browser rejects format evidence")
        result = run("inspect", root / "project")[0]
        check(result["diagnostics"][0]["code"] == "no_matching_role", "plain owner directory explains absence of artifact role")

        database = root / "state/index.sqlite"
        subprocess.run([binary, "scan", "--database", str(database), str(root / "project")],
                       capture_output=True, text=True, timeout=30, check=True)
        check(run("issues", "--database", database, document=True) == [], "complete owned scan has no marked locations")
        run("issues", "--database", database, "--limit", "invalid", success=False)
        issue_database = root / "issues/index.sqlite"
        subprocess.run([binary, "scan", "--database", str(issue_database), str(root / "project"), str(root / "missing")],
                       capture_output=True, text=True, timeout=30, check=True)
        issues = run("issues", "--database", issue_database, "--limit", "1", document=True)
        check(len(issues) == 1 and issues[0]["error"] and issues[0]["path"]["bytes"], "marked scan locations are inspectable")
        results = run("classify", "--database", database, "--jsonl")
        check(len(results) == 2 and results[-1]["matches"] == 1, "stream matches then summary")
        check(results[0]["totalsFinalized"] and results[0]["indexedFileCount"] == 1, "indexed totals")
        profiled = subprocess.run([binary, "classify", "--database", str(database), "--jsonl", "--profile"],
                                  capture_output=True, text=True, timeout=30, check=True)
        timings = json.loads(profiled.stderr)
        check(timings["totalSeconds"] >= timings["ruleSeconds"] >= 0 and timings["indexAndFilteringSeconds"] >= 0, "separate classification stage timings on stderr")
        file("project/node_modules/changed-since-scan")
        results = run("classify", "--database", database, "--jsonl")
        check(results == [{"locations": 0, "matches": 0, "staleLocations": 1, "candidateLocations": 1, "skippedLocations": 1}], "stale candidate refused; ordinary owner directory needs no metadata probe")

    # Read-only check of the OS-provided user temp root, including trailing-slash normalization.
    temporary = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    result = run("inspect", os.path.realpath(temporary))[0]
    check(result["locationRole"] == "temporary-location", "OS user temp location")

    # Shell completion generation and exit status 2 on invalid usage.
    for shell, marker in [("bash", "complete -F _dirlume_completions dirlume"), ("zsh", "#compdef dirlume"), ("fish", "complete -c dirlume")]:
        completed = subprocess.run([binary, "completions", shell], capture_output=True, text=True, timeout=30)
        check(completed.returncode == 0 and marker in completed.stdout, f"completions {shell}")
    for bad_args in [["completions"], ["completions", "pwsh"], ["completions", "bash", "extra"]]:
        bad = subprocess.run([binary, *bad_args], capture_output=True, text=True, timeout=30)
        check(bad.returncode == 2 and bool(bad.stderr.strip()), f"completions usage error for {bad_args}")

    print(json.dumps({"checks": checks, "hostCacheMutations": 0, "status": "passed"}, sort_keys=True))


if __name__ == "__main__":
    main()

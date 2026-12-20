#!/usr/bin/env python3
# Copyright (c) 2026 Convexio GmbH
# SPDX-License-Identifier: MIT

"""Generate dependency-free artifacts with available installed tools in isolated roots."""
from __future__ import annotations

import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import platform
import py_compile
import re
import signal
import shutil
import subprocess
import sys
import tempfile

from evaluator import classify

ROOT = Path(__file__).resolve().parent
RULES = {r["id"]:r for r in json.loads((ROOT/"rules.json").read_text())["rules"]}
BASE_ENV = {k:v for k,v in os.environ.items()
            if k in {"PATH","TMPDIR","DEVELOPER_DIR","SDKROOT","LANG","LC_ALL"}}


def main():
    commands, observations, assertions = [], [], []
    with tempfile.TemporaryDirectory(prefix="dirlume-sp005-real-") as temporary:
        root = Path(temporary).resolve()

        def clean(text):
            return text.replace(str(root),"<FIXTURE>").replace(str(Path.home()),"<HOME>")

        def write(path,text):
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_text(text)

        def command(label,args,cwd,env=None,timeout=120):
            print("Running " + label,flush=True)
            merged = dict(BASE_ENV)
            merged.update(env or {})
            process = subprocess.Popen(args,cwd=cwd,env=merged,text=True,
                                       stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                                       start_new_session=True)
            try:
                stdout,stderr = process.communicate(timeout=timeout)
                row={"label":label,"argv":[clean(str(a)) for a in args],
                     "exit_code":process.returncode,"stdout":clean(stdout)[-4000:],
                     "stderr":clean(stderr)[-4000:]}
            except subprocess.TimeoutExpired:
                os.killpg(process.pid,signal.SIGTERM)
                try:
                    process.communicate(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid,signal.SIGKILL)
                    process.communicate()
                row={"label":label,"argv":[clean(str(a)) for a in args],"timeout":True}
            commands.append(row)
            return row

        def tool(name):
            executable=shutil.which(name)
            if not executable:
                return None
            return executable

        def version(name,args=None,env=None):
            executable=tool(name)
            if not executable:
                return {"available":False}
            result=command(name+"-version",[executable]+(args or ["--version"]),root,env,timeout=20)
            return {"available":True,"version":result.get("stdout") or result.get("stderr"),
                    "exit_code":result.get("exit_code"),
                    "executable_sha256":hashlib.sha256(Path(executable).resolve().read_bytes()).hexdigest()}

        versions = {}
        for name in ["cargo","rustc","swift","go","node","npm","ruff"]:
            versions[name]=version(name,["version"] if name=="go" else None)

        def observe(label,rule_id,candidate,binding=False):
            relative=candidate.relative_to(root).as_posix()
            facts={"version_status":"observed-local",
                   "regeneration_inputs":"unknown","modification_status":"unknown"}
            if binding:
                facts["binding"]={"candidate":relative,"family":RULES[rule_id]["family"],
                                  "provenance":"probe-controlled command cache path"}
            exists=candidate.is_dir()
            entries=[]
            if exists:
                for entry in candidate.rglob("*"):
                    if len(entries)>=80: break
                    entries.append(entry.relative_to(candidate).as_posix())
            outcome=classify(root,RULES[rule_id],relative,facts)
            observations.append({"label":label,"rule_id":rule_id,"candidate":relative,
                                 "exists":exists,"sample_entries":sorted(entries),
                                 "actual":outcome,
                                 "interpretation":"measured recognition" if outcome["recognized"]
                                 else "predicate mismatch or absent artifact; support not declared"})
            return outcome

        cargo=root/"cargo-project"
        write(cargo/"Cargo.toml",'[package]\nname="dirlume_fixture"\nversion="0.0.0"\nedition="2024"\n')
        write(cargo/"src/main.rs",'fn main() {}\n')
        if versions["cargo"]["available"]:
            env={"CARGO_HOME":str(root/"cargo-home"),"CARGO_TARGET_DIR":str(cargo/"target"),
                 "CARGO_NET_OFFLINE":"true","RUSTUP_AUTO_INSTALL":"0"}
            command("cargo-build",[tool("cargo"),"build","--offline"],cargo,env)
            observe("cargo-target","rust.target",cargo/"target")

        swift=root/"swift-project"
        write(swift/"Package.swift",'// swift-tools-version:6.0\nimport PackageDescription\nlet package = Package(name:"Fixture",platforms:[.macOS("27.0")],targets:[.executableTarget(name:"Fixture")])\n')
        write(swift/"Sources/Fixture/main.swift",'print("fixture")\n')
        if versions["swift"]["available"]:
            command("swift-build",[tool("swift"),"build","--package-path",str(swift),
                    "--cache-path",str(root/"swift-cache"),"--config-path",str(root/"swift-config"),
                    "--security-path",str(root/"swift-security"),"--scratch-path",str(swift/".build"),
                    "--manifest-cache","local","--disable-dependency-cache","--disable-netrc"],
                    swift,{"CLANG_MODULE_CACHE_PATH":str(root/"clang-modules"),
                           "SWIFTPM_MODULECACHE_OVERRIDE":str(root/"swift-modules")})
            observe("swiftpm-build","swift.build",swift/".build")

        go=root/"go-project"
        write(go/"go.mod","module example.invalid/fixture\ngo 1.27.0\n")
        write(go/"main.go","package main\nfunc main() {}\n")
        if versions["go"]["available"]:
            go_cache=root/"go-cache"
            command("go-build",[tool("go"),"build","-o",str(go/"fixture"),"."],go,
                    {"GOCACHE":str(go_cache),"GOMODCACHE":str(root/"go-mod"),
                     "GOPATH":str(root/"go-path"),"GOENV":"off","GOTOOLCHAIN":"local",
                     "GOPROXY":"off","GOSUMDB":"off","GOTELEMETRY":"off","CGO_ENABLED":"0"})
            observe("go-build-cache","go.build",go_cache,True)

        npm=root/"npm-project"
        write(npm/"package.json",'{"name":"fixture","version":"0.0.0","dependencies":{"sample":"file:../local-dep"}}')
        sentinel=root/"npm-script-must-not-run"
        write(root/"local-dep/package.json",json.dumps({"name":"sample","version":"1.0.0",
              "scripts":{"postinstall":"touch "+str(sentinel)}}))
        write(root/"empty-user-npmrc","")
        write(root/"empty-global-npmrc","")
        write(root/"empty-yarnrc","")
        if versions["npm"]["available"]:
            npm_cache=root/"npm-cache"
            command("npm-local-install",[tool("npm"),"install","--offline","--ignore-scripts",
                    "--no-audit","--no-fund","--install-links",
                    "--userconfig",str(root/"empty-user-npmrc"),
                    "--globalconfig",str(root/"empty-global-npmrc"),"--cache",str(npm_cache)],
                    npm,{"NPM_CONFIG_UPDATE_NOTIFIER":"false"})
            assertions.append({"name":"npm-postinstall-not-executed","passed":not sentinel.exists()})
            observe("npm-dependencies","js.dependencies",npm/"node_modules")
            observe("npm-download-cache","npm.download",npm_cache/"_cacache",True)

        package_env={"NPM_CONFIG_USERCONFIG":str(root/"empty-user-npmrc"),
                     "NPM_CONFIG_GLOBALCONFIG":str(root/"empty-global-npmrc"),
                     "XDG_CONFIG_HOME":str(root/"xdg-config"),
                     "XDG_CACHE_HOME":str(root/"xdg-cache"),
                     "PNPM_HOME":str(root/"pnpm-home"),
                     "COREPACK_ENABLE_NETWORK":"0","COREPACK_ENABLE_DOWNLOAD_PROMPT":"0",
                     "COREPACK_HOME":str(root/"corepack")}
        versions["pnpm"]=version("pnpm",env=package_env)
        pnpm=root/"pnpm-project"
        write(pnpm/"package.json",'{"name":"fixture","version":"0.0.0","dependencies":{"sample":"file:../local-dep"}}')
        if versions["pnpm"]["available"] and versions["pnpm"]["exit_code"] == 0:
            pnpm_store=root/"pnpm-store"
            command("pnpm-local-install",[tool("pnpm"),"install","--offline","--ignore-scripts",
                    "--store-dir",str(pnpm_store),"--reporter=append-only"],pnpm,package_env)
            assertions.append({"name":"pnpm-postinstall-not-executed","passed":not sentinel.exists()})
            observe("pnpm-dependencies","js.dependencies",pnpm/"node_modules")
            observe("pnpm-store","pnpm.store",pnpm_store,True)

        yarn_env=dict(package_env)
        yarn_env.update({"YARN_ENABLE_NETWORK":"false","YARN_ENABLE_SCRIPTS":"false",
                         "YARN_ENABLE_GLOBAL_CACHE":"false","YARN_IGNORE_PATH":"true",
                         "YARN_GLOBAL_FOLDER":str(root/"yarn-global"),
                         "YARN_CACHE_FOLDER":str(root/"yarn-cache"),
                         "YARN_RC_FILENAME":".dirlume-probe-only-yarnrc.yml"})
        versions["yarn"]=version("yarn",env=yarn_env)
        yarn=root/"yarn-project"
        write(yarn/"package.json",'{"name":"fixture","version":"0.0.0","dependencies":{"sample":"file:../local-dep"}}')
        if versions["yarn"]["available"] and versions["yarn"]["exit_code"] == 0:
            match=re.search(r"(\d+)\.\d+\.\d+",versions["yarn"]["version"] or "")
            major=int(match.group(1)) if match else 0
            if major == 1:
                yarn_args=["install","--offline","--ignore-scripts","--non-interactive",
                           "--no-default-rc","--use-yarnrc",str(root/"empty-yarnrc"),
                           "--cache-folder",str(root/"yarn-cache")]
            elif major >= 2:
                yarn_args=["install","--mode=skip-builds"]
            else:
                yarn_args=[]
            if yarn_args:
                command("yarn-local-install",[tool("yarn")]+yarn_args,yarn,yarn_env)
                assertions.append({"name":"yarn-postinstall-not-executed","passed":not sentinel.exists()})
                observe("yarn-cache","yarn.download",root/"yarn-cache",True)

        python=root/"python-project"
        write(python/"pyproject.toml",'[project]\nname="fixture"\nversion="0.0.0"\n')
        write(python/"sample.py","value = 1\n")
        command("stdlib-venv",[sys.executable,"-m","venv","--without-pip",str(python/".venv")],python)
        py_compile.compile(str(python/"sample.py"),doraise=True)
        observe("python-venv","python.venv",python/".venv")
        observe("python-bytecode","python.bytecode",python/"__pycache__")
        if versions["ruff"]["available"]:
            command("ruff-cache",[tool("ruff"),"check","--isolated","--cache-dir",
                    str(python/".ruff_cache"),"--output-format","json",str(python/"sample.py")],python)
            observe("ruff-cache","python.ruff",python/".ruff_cache")

        gradle=root/"gradle-project"
        write(gradle/"settings.gradle","rootProject.name = 'fixture'\n")
        write(gradle/"build.gradle","plugins { id 'java' }\n")
        write(gradle/"src/main/java/Example.java","public class Example {}\n")
        gradle_env={"GRADLE_USER_HOME":str(root/"gradle-home"),
                    "GRADLE_OPTS":"-Duser.home="+str(root/"java-home")}
        if tool("gradle"):
            versions["gradle"]=command("gradle-version",[tool("gradle"),"--version"],
                                       gradle,gradle_env,30)
            command("gradle-classes",[tool("gradle"),"--offline","--no-daemon","--console=plain",
                    "--gradle-user-home",str(root/"gradle-home"),
                    "--project-cache-dir",str(gradle/".gradle"),"classes"],
                    gradle,gradle_env)
            observe("gradle-build","gradle.build",gradle/"build")
            observe("gradle-project-cache","gradle.project-cache",gradle/".gradle")
        else:
            versions["gradle"]={"available":False}

        maven=root/"maven-project"
        write(maven/"pom.xml",'<project><modelVersion>4.0.0</modelVersion><groupId>example.invalid</groupId><artifactId>fixture</artifactId><version>0.0.0</version></project>')
        write(root/"empty-settings.xml","<settings/>")
        if tool("mvn"):
            maven_env={"MAVEN_OPTS":"-Duser.home="+str(root/"java-home")}
            versions["maven"]=command("maven-version",[tool("mvn"),"--version"],maven,maven_env,30)
            command("maven-offline-compile",[tool("mvn"),"--offline","--batch-mode",
                    "--settings",str(root/"empty-settings.xml"),
                    "--global-settings",str(root/"empty-settings.xml"),
                    "-Dmaven.repo.local="+str(root/"maven-repository"),"compile"],
                    maven,maven_env)
            observe("maven-target","maven.target",maven/"target")
        else:
            versions["maven"]={"available":False}

        for name in ["pytest","mypy","dotnet","nox","tox","poetry"]:
            versions[name]={"available":bool(tool(name)),
                            "executed":False,"reason":"not part of dependency-free artifact run"}

        report={
            "schema_version":1,"collected_at":dt.datetime.now(dt.timezone.utc).isoformat(),
            "environment":{"python":platform.python_version(),"system":platform.system(),
                           "machine":platform.machine(),
                           "scope":"new temporary root outside user-home ancestry; explicit per-tool caches/config; HOME not overridden"},
            "tools":versions,"commands":commands,"observations":observations,"assertions":assertions,
            "summary":{"artifact_observations":len(observations),
                       "recognized_by_synthetic_predicate":sum(o["actual"]["recognized"] for o in observations),
                       "predicate_mismatches_or_absent_artifacts":sum(not o["actual"]["recognized"] for o in observations),
                       "command_failures":sum(c.get("exit_code")!=0 for c in commands),
                       "assertions_passed":sum(a["passed"] for a in assertions)},
            "executed_sources_sha256":{name:hashlib.sha256((ROOT/name).read_bytes()).hexdigest()
                                      for name in ["real_layouts.py","evaluator.py","rules.json"]},
        }
    report["fixtures_removed"]=not root.exists()
    (ROOT/"evidence/real-layouts.json").write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(report["summary"],indent=2),flush=True)
    raise SystemExit(any(not a["passed"] for a in assertions))


if __name__=="__main__":
    main()

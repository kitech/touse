#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
multi - 统一多语言构建/运行工具
"""

from __future__ import annotations

import argparse
import atexit
import ctypes
import fnmatch
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import threading
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Optional, Union

__version__ = "1.0.0"
IS_WINDOWS = sys.platform == "win32"
IS_LINUX = sys.platform.startswith("linux")


# ==========================================================================
# 数据结构
# ==========================================================================

@dataclass(frozen=True)
class Opt:
    name: str
    flags: tuple[str, ...]
    takes_value: bool = False
    metavar: str = ""
    help: str = ""


UNIVERSAL_OPTS: dict[str, Opt] = {
    "release":       Opt("release",       ("-r", "--release"),   help="生产模式"),
    "verbose":       Opt("verbose",       ("-v", "--verbose"),   help="工具详细输出"),
    "quiet":         Opt("quiet",         ("-q", "--quiet"),     help="工具静默"),
    "jobs":          Opt("jobs",          ("-j", "--jobs"),      takes_value=True, metavar="N"),
    "filter":        Opt("filter",        ("-k", "--filter"),    takes_value=True, metavar="PAT"),
    "watch":         Opt("watch",         ("-w", "--watch"),     help="监听模式"),
    "env":           Opt("env",           ("-e", "--env"),       takes_value=True, metavar="K=V"),
    "port":          Opt("port",          ("-p", "--port"),      takes_value=True, metavar="PORT"),
    "coverage":      Opt("coverage",      ("--coverage",),       help="覆盖率"),
    "fail_fast":     Opt("fail_fast",     ("--fail-fast",),      help="首次失败即停"),
    "timeout":       Opt("timeout",       ("--timeout",),        takes_value=True, metavar="SEC"),
    "no_cache":      Opt("no_cache",      ("--no-cache",),       help="跳过缓存"),
    "all_features":  Opt("all_features",  ("--all-features",),   help="全部特性"),
    "profile":       Opt("profile",       ("--profile",),        takes_value=True, metavar="NAME"),
    "target":        Opt("target",        ("--target",),         takes_value=True, metavar="SPEC"),
    "check":         Opt("check",         ("--check",),          help="只检查不改写"),
    "fix":           Opt("fix",           ("--fix",),            help="自动修复"),
    "dev":           Opt("dev",           ("-D", "--dev"),       help="开发依赖"),
    "exact":         Opt("exact",         ("--exact",),          help="精确版本"),
    "update":        Opt("update",        ("-u", "--update"),    help="更新依赖"),
    "tag":           Opt("tag",           ("--tag",),            takes_value=True, metavar="NAME"),
    "registry":      Opt("registry",      ("--registry",),       takes_value=True, metavar="NAME"),
    "allow_dirty":   Opt("allow_dirty",   ("--allow-dirty",),    help="允许有未提交改动"),
    "no_verify":     Opt("no_verify",     ("--no-verify",),      help="跳过校验"),
    "out_dir":       Opt("out_dir",       ("-o", "--out-dir"),   takes_value=True, metavar="DIR"),
    "flat":          Opt("flat",          ("--flat",)),
    "depth":         Opt("depth",         ("-d", "--depth"),     takes_value=True, metavar="N"),
    "all_deps":      Opt("all_deps",      ("--all",),            help="包含全部传递依赖"),
    "yes":           Opt("yes",           ("-y", "--yes"),       help="非交互"),
    "global_":       Opt("global_",       ("-g", "--global"),    help="全局安装"),
}


ACTION_OPTS: dict[str, set[str]] = {
    "build":     {"release", "verbose", "quiet", "jobs", "all_features", "profile", "target", "no_cache", "env"},
    "run":       {"release", "verbose", "quiet", "env", "port", "profile", "watch"},
    "test":      {"release", "verbose", "quiet", "jobs", "filter", "coverage", "watch",
                  "fail_fast", "timeout", "no_cache", "all_features", "env"},
    "clean":     {"verbose", "quiet", "all_deps"},
    "deps":      {"verbose", "quiet", "no_cache", "env"},
    "fmt":       {"verbose", "quiet", "check"},
    "lint":      {"verbose", "quiet", "fix"},
    "check":     {"verbose", "quiet", "all_features", "no_cache", "env"},
    "doc":       {"verbose", "quiet", "all_features", "out_dir"},
    "bench":     {"verbose", "quiet", "filter", "all_features", "release"},
    "pack":      {"verbose", "quiet", "out_dir", "no_cache"},
    "publish":   {"verbose", "quiet", "tag", "registry", "allow_dirty", "no_verify"},
    "outdated":  {"verbose", "quiet", "all_deps"},
    "audit":     {"verbose", "quiet"},
    "tree":      {"verbose", "quiet", "flat", "depth", "dev"},
    "freeze":    {"verbose", "quiet"},
    "version":   {"verbose", "quiet"},
    "install-local": {"verbose", "quiet"},
    "get":       {"verbose", "quiet", "dev", "exact", "update", "global_", "yes", "env"},
    "remove":    {"verbose", "quiet", "env"},
    "search":    {"verbose", "quiet"},
}


@dataclass
class Cmd:
    argv: Union[list[str], str]
    passthrough: list[str] = field(default_factory=list)
    shell: bool = False
    cwd: Optional[Path] = None   # 在 workspace 内再切目录（少数场景）


@dataclass
class Trans:
    tool: list[str] = field(default_factory=list)
    script: list[str] = field(default_factory=list)


Translator = Callable[[str, dict, Cmd], Trans]
ActionFactory = Callable[[Path, list[str], dict], Optional[Union[Cmd, list[Cmd]]]]


@dataclass
class ActionSpec:
    factory: ActionFactory
    translate: Translator = lambda a, o, c: Trans()
    arg_mode: str = "passthrough"   # passthrough | positional | none
    skip_reason: str = ""


@dataclass
class Adapter:
    name: str
    detect: Callable[["Detector"], tuple[int, list[str]]]
    actions: dict[str, ActionSpec]


@dataclass
class Workspace:
    path: Path
    adapter: Adapter
    score: int
    reasons: list[str]
    rel: str = "."

    def label(self) -> str:
        return f"[{self.rel}]" if self.rel != "." else "[.]"


# ==========================================================================
# 检测器
# ==========================================================================

IGNORE_DIRS = {
    ".git", ".hg", ".svn", ".idea", ".vscode", ".vs",
    "node_modules", "bower_components", "vendor", "Pods",
    "target", "build", "dist", "out", "obj",
    "venv", ".venv", "env", "__pycache__", ".tox",
    ".mypy_cache", ".pytest_cache", ".ruff_cache", ".cache",
    ".gradle", ".next", ".nuxt", ".svelte-kit", ".parcel-cache",
    "coverage", ".nyc_output", "htmlcov",
    "tests", "test", "spec", "docs", "examples", "fixtures",
}
IGNORE_FILES = {".DS_Store", "Thumbs.db"}


class Detector:
    def __init__(self, root: Path, max_depth: int = 3) -> None:
        self.root = root
        self.max_depth = max_depth
        self._files: Optional[list[Path]] = None
        self._ext: Optional[Counter] = None

    def walk(self) -> list[Path]:
        if self._files is not None:
            return self._files
        files: list[Path] = []
        try:
            for dirpath, dirnames, filenames in os.walk(self.root):
                p = Path(dirpath)
                depth = len(p.relative_to(self.root).parts)
                dirnames[:] = [d for d in dirnames
                               if d not in IGNORE_DIRS and not d.startswith(".")]
                if depth >= self.max_depth:
                    dirnames[:] = []
                for fn in filenames:
                    if fn in IGNORE_FILES or fn.startswith(".#"):
                        continue
                    files.append(p / fn)
        except OSError:
            pass
        self._files = files
        return files

    def ext_count(self, *exts: str) -> int:
        if self._ext is None:
            self._ext = Counter(f.suffix.lower() for f in self.walk())
        return sum(self._ext.get(e.lower(), 0) for e in exts)

    def root_exists(self, *names: str) -> bool:
        return any((self.root / n).exists() for n in names)

    def find_named(self, *names: str) -> bool:
        s = set(names)
        return any(f.name in s for f in self.walk())


def _score(*items: tuple[int, str]) -> tuple[int, list[str]]:
    s = sum(x[0] for x in items)
    r = [x[1] for x in items if x[0] > 0]
    return s, r


def _ext_sig(d: Detector, *exts: str, per: int = 2, cap: int = 40) -> tuple[int, str]:
    n = d.ext_count(*exts)
    if n == 0:
        return 0, ""
    return min(n * per, cap), f"{n}×{exts[0]}"


# ---- 各语言检测 ----
def detect_rust(d: Detector):
    return _score(
        (100, "Cargo.toml") if d.root_exists("Cargo.toml") else (0, ""),
        (10, "Cargo.lock") if d.root_exists("Cargo.lock") else (0, ""),
        _ext_sig(d, ".rs"),
    )


def detect_go(d: Detector):
    return _score(
        (100, "go.mod") if d.root_exists("go.mod") else (0, ""),
        _ext_sig(d, ".go"),
    )


def detect_node(d: Detector):
    parts = [
        (100, "package.json") if d.root_exists("package.json") else (0, ""),
        (30, "tsconfig.json") if d.root_exists("tsconfig.json") else (0, ""),
    ]
    for lock in ("package-lock.json", "yarn.lock", "pnpm-lock.yaml"):
        if d.root_exists(lock):
            parts.append((10, lock)); break
    parts.append(_ext_sig(d, ".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx", ".mts", ".cts"))
    if d.root_exists("vite.config.ts", "vite.config.js", "next.config.js", "next.config.mjs"):
        parts.append((20, "framework"))
    return _score(*parts)


def detect_python(d: Detector):
    parts = [
        (100, "pyproject.toml") if d.root_exists("pyproject.toml") else (0, ""),
        (80, "setup.py") if d.root_exists("setup.py", "setup.cfg") else (0, ""),
    ]
    for lock in ("poetry.lock", "Pipfile", "requirements.txt", "uv.lock"):
        if d.root_exists(lock):
            parts.append((20, lock)); break
    parts.append(_ext_sig(d, ".py", ".pyx", ".pyi"))
    return _score(*parts)


def detect_java_maven(d: Detector):
    return _score(
        (100, "pom.xml") if d.root_exists("pom.xml") else (0, ""),
        _ext_sig(d, ".java", per=1, cap=20),
    )


def detect_java_gradle(d: Detector):
    return _score(
        (100, "build.gradle") if d.root_exists("build.gradle", "build.gradle.kts") else (0, ""),
        (5, "gradlew") if d.root_exists("gradlew") else (0, ""),
        _ext_sig(d, ".java", ".kt", per=1, cap=20),
    )


def detect_dotnet(d: Detector):
    n = d.ext_count(".csproj") + d.ext_count(".fsproj") + d.ext_count(".sln")
    return _score(
        (100, f"{n}×*.csproj") if n else (0, ""),
        _ext_sig(d, ".cs", ".fs", per=1, cap=20),
    )


def detect_ruby(d: Detector):
    return _score(
        (100, "Gemfile") if d.root_exists("Gemfile") else (0, ""),
        (10, "Rakefile") if d.find_named("Rakefile", "config.ru") else (0, ""),
        _ext_sig(d, ".rb"),
    )


def detect_php(d: Detector):
    return _score(
        (100, "composer.json") if d.root_exists("composer.json") else (0, ""),
        _ext_sig(d, ".php"),
    )


def detect_cmake(d: Detector):
    return _score(
        (100, "CMakeLists.txt") if d.root_exists("CMakeLists.txt") else (0, ""),
        _ext_sig(d, ".c", ".cc", ".cpp", ".cxx", ".h", ".hpp"),
    )


def detect_make(d: Detector):
    if d.root_exists("GNUmakefile", "Makefile", "makefile"):
        return 20, ["Makefile"]
    return 0, []


# ==========================================================================
# 统一参数翻译
# ==========================================================================

def rust_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "release": t.tool.append("--release")
        elif k == "verbose": t.tool.append("-v")
        elif k == "quiet": t.tool.append("-q")
        elif k == "jobs": t.tool += ["-j", str(v)]
        elif k == "all_features": t.tool.append("--all-features")
        elif k == "profile": t.tool += ["--profile", str(v)]
        elif k == "target": t.tool += ["--target", str(v)]
        elif k == "no_cache": t.tool.append("--offline")
        elif k == "filter" and action == "test": t.tool.append(str(v))
        elif k == "port": t.script += ["--port", str(v)]
    return t


def go_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "verbose": t.tool.append("-v")
        elif k == "jobs": t.tool += ["-p", str(v)]
        elif k == "release": t.tool += ["-ldflags", "-s -w"]
        elif k == "no_cache": t.tool.append("-a")
        elif k == "filter" and action == "test": t.tool += ["-run", str(v)]
        elif k == "fail_fast" and action == "test": t.tool.append("-failfast")
        elif k == "coverage" and action == "test": t.tool.append("-cover")
        elif k == "timeout" and action == "test": t.tool += ["-timeout", f"{v}s"]
        elif k == "port": t.script += ["--port", str(v)]
    return t


def node_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "verbose": t.tool += ["--loglevel", "verbose"]
        elif k == "quiet": t.tool.append("--silent")
        elif k == "no_cache": t.tool.append("--prefer-offline")
        elif k == "filter" and action == "test": t.script += ["--filter", str(v)]
        elif k == "coverage" and action == "test": t.script.append("--coverage")
        elif k == "watch" and action in ("test", "run"): t.script.append("--watch")
        elif k == "port": t.script += ["--port", str(v)]
    return t


def py_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if action == "test":
            if k == "verbose": t.tool.append("-v")
            elif k == "quiet": t.tool.append("-q")
            elif k == "filter": t.tool += ["-k", str(v)]
            elif k == "coverage": t.tool.append("--cov")
            elif k == "jobs": t.tool += ["-n", str(v)]
            elif k == "fail_fast": t.tool.append("-x")
            elif k == "timeout": t.tool.append(f"--timeout={v}")
        elif action == "build":
            if k == "verbose": t.tool.append("-v")
            elif k == "no_cache": t.tool.append("--no-isolation")
        elif action == "run":
            if k == "port": t.tool += ["--port", str(v)]
        elif action in ("fmt", "lint", "check"):
            if k == "check": t.tool.append("--check")
            elif k == "fix": t.tool.append("--fix")
    return t


def mvn_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "verbose": t.tool.append("-X")
        elif k == "quiet": t.tool.append("-q")
        elif k == "jobs": t.tool += ["-T", str(v)]
        elif k == "profile": t.tool.append(f"-P{v}")
        elif k == "no_cache": t.tool.append("-o")
        elif k == "filter" and action == "test": t.tool.append(f"-Dtest={v}")
        elif k == "fail_fast" and action == "test": t.tool.append("-ff")
        elif k == "tag" and action == "publish": t.tool.append(f"-Drevision={v}")
    return t


def gradle_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "verbose": t.tool.append("--info")
        elif k == "quiet": t.tool.append("-q")
        elif k == "jobs": t.tool += ["--max-workers", str(v)]
        elif k == "no_cache": t.tool.append("--no-build-cache")
        elif k == "filter" and action == "test": t.tool += ["--tests", str(v)]
    return t


def dotnet_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    t = Trans()
    for k, v in opts.items():
        if k == "release": t.tool += ["-c", "Release"]
        elif k == "verbose": t.tool += ["-v", "detailed"]
        elif k == "quiet": t.tool += ["-v", "quiet"]
        elif k == "jobs": t.tool.append(f"-m:{v}")
        elif k == "no_cache": t.tool.append("--no-incremental")
        elif k == "target": t.tool += ["-f", str(v)]
        elif k == "filter" and action == "test": t.tool += ["--filter", str(v)]
        elif k == "coverage" and action == "test": t.tool += ["--collect", "XPlat Code Coverage"]
        elif k == "port": t.script += ["--port", str(v)]
    return t


def null_translate(action: str, opts: dict, cmd: Cmd) -> Trans:
    return Trans()


# ==========================================================================
# 通用工具函数
# ==========================================================================

def _read_json(p: Path) -> Optional[dict]:
    try:
        return json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def _local_bin(d: Path, name: str) -> bool:
    return (d / "node_modules" / ".bin" / name).exists()


def _module_available(mod: str) -> bool:
    try:
        return subprocess.run(
            [sys.executable, "-c", f"import {mod}"],
            capture_output=True, timeout=5
        ).returncode == 0
    except (subprocess.TimeoutExpired, OSError):
        return False


def _gradle(d: Path) -> str:
    return "./gradlew" if (d / "gradlew").exists() else "gradle"


def _node_pm(d: Path) -> str:
    if (d / "pnpm-lock.yaml").exists() and shutil.which("pnpm"): return "pnpm"
    if (d / "yarn.lock").exists() and shutil.which("yarn"):       return "yarn"
    return "npm"


def _py_pm(d: Path) -> tuple[str, list[str]]:
    if (d / "uv.lock").exists() and shutil.which("uv"):         return "uv", ["uv"]
    if (d / "poetry.lock").exists() and shutil.which("poetry"): return "poetry", ["poetry"]
    if (d / "pdm.lock").exists() and shutil.which("pdm"):       return "pdm", ["pdm"]
    if (d / "Pipfile").exists() and shutil.which("pipenv"):     return "pipenv", ["pipenv"]
    return "pip", [sys.executable, "-m", "pip"]


def _node_scripts(d: Path) -> dict:
    return (_read_json(d / "package.json") or {}).get("scripts") or {}


def _find_unique(d: Path, pattern: str) -> Optional[Path]:
    hits = list(d.glob(pattern))
    return hits[0] if len(hits) == 1 else None


# ==========================================================================
# 各语言动作工厂
# ==========================================================================

# ---------- Rust ----------
def rust_build(d, args, opts):
    if opts.get("target") or opts.get("profile"):
        return Cmd(["cargo", "build"])
    return Cmd(["cargo", "build"])

def rust_run(d, args, opts):   return Cmd(["cargo", "run"], passthrough=["--"])
def rust_test(d, args, opts):  return Cmd(["cargo", "test"])
def rust_clean(d, args, opts): return Cmd(["cargo", "clean"])
def rust_deps(d, args, opts):  return Cmd(["cargo", "fetch"])
def rust_fmt(d, args, opts):   return Cmd(["cargo", "fmt"], passthrough=["--"])
def rust_lint(d, args, opts):  return Cmd(["cargo", "clippy"], passthrough=["--"])
def rust_check(d, args, opts): return Cmd(["cargo", "check"])
def rust_doc(d, args, opts):   return Cmd(["cargo", "doc", "--no-deps"])
def rust_bench(d, args, opts): return Cmd(["cargo", "bench"])
def rust_pack(d, args, opts):  return Cmd(["cargo", "package"])
def rust_publish(d, args, opts): return Cmd(["cargo", "publish"])
def rust_tree(d, args, opts):  return Cmd(["cargo", "tree"])
def rust_freeze(d, args, opts): return Cmd(["cargo", "tree", "--prefix", "none"])
def rust_version(d, args, opts): return Cmd("cargo --version && rustc --version", shell=True)

def rust_outdated(d, args, opts):
    if not shutil.which("cargo-outdated"): return None
    return Cmd(["cargo", "outdated"])

def rust_audit(d, args, opts):
    if not shutil.which("cargo-audit"): return None
    return Cmd(["cargo", "audit"])

def rust_get(d, args, opts):
    if opts.get("global_"):
        cmds = []
        for spec in _parse_specs(args):
            argv = ["cargo", "install", spec.name]
            if spec.version: argv += ["--version", spec.version]
            cmds.append(Cmd(argv))
        return cmds or None
    if opts.get("update") and not args:
        return Cmd(["cargo", "update"])
    if opts.get("update"):
        return [Cmd(["cargo", "update", "-p", s.name]) for s in _parse_specs(args)]
    cmds = []
    for spec in _parse_specs(args):
        argv = ["cargo", "add", spec.name]
        if spec.version: argv.append(f"{spec.name}@{spec.version}")
        if opts.get("dev"): argv.append("--dev")
        if opts.get("exact"): argv.append("--exact")
        cmds.append(Cmd(argv))
    return cmds or None

def rust_remove(d, args, opts):
    return Cmd(["cargo", "remove"] + args) if args else None

def rust_search(d, args, opts):
    return Cmd(["cargo", "search"] + args) if args else None

def rust_install_local(d, args, opts):
    return Cmd(["cargo", "install", "--path", "."])


# ---------- Go ----------
def go_build(d, args, opts):  return Cmd(["go", "build", "./..."])
def go_run(d, args, opts):    return Cmd(["go", "run", "."], passthrough=["--"])
def go_test(d, args, opts):   return Cmd(["go", "test", "./..."])
def go_clean(d, args, opts):  return Cmd(["go", "clean"])
def go_deps(d, args, opts):   return Cmd(["go", "mod", "download"])
def go_fmt(d, args, opts):    return Cmd(["go", "fmt", "./..."])
def go_lint(d, args, opts):   return Cmd(["go", "vet", "./..."])
def go_check(d, args, opts):  return Cmd(["go", "vet", "./..."])
def go_doc(d, args, opts):    return Cmd(["go", "doc", "./..."])
def go_bench(d, args, opts):  return Cmd(["go", "test", "-bench=.", "-benchmem", "./..."])
def go_tree(d, args, opts):   return Cmd(["go", "mod", "graph"])
def go_freeze(d, args, opts): return Cmd(["go", "list", "-m", "all"])
def go_version(d, args, opts): return Cmd(["go", "version"])

def go_outdated(d, args, opts):
    if shutil.which("go-mod-outdated"):
        return Cmd(["go", "mod", "outdated"])
    return Cmd(["go", "list", "-m", "-u", "all"])

def go_audit(d, args, opts):
    if not shutil.which("govulncheck"): return None
    return Cmd(["govulncheck", "./..."])

def go_get(d, args, opts):
    if opts.get("global_"):
        return [Cmd(["go", "install",
                     s.name + (f"@{s.version}" if s.version else "")])
                for s in _parse_specs(args)]
    if opts.get("update"):
        if not args: return Cmd(["go", "get", "-u", "./..."])
        for s in _parse_specs(args):
            if s.version and not _go_ver_ok(s.version):
                raise ValueError(f"go 不支持版本范围: {s.name}@{s.version}")
        return Cmd(["go", "get", "-u"] + [s.name for s in _parse_specs(args)])
    specs = _parse_specs(args)
    for s in specs:
        if s.version and not _go_ver_ok(s.version):
            raise ValueError(f"go 不支持版本范围: {s.name}@{s.version}")
    return Cmd(["go", "get"] + [s.name + (f"@{s.version}" if s.version else "") for s in specs]) if args else None

def go_remove(d, args, opts):
    if not args: return None
    # 两步：edit 后 tidy
    return [
        Cmd(["go", "mod", "edit"] + [f"-droprequire={a}" for a in args]),
        Cmd(["go", "mod", "tidy"]),
    ]

def go_install_local(d, args, opts):
    return Cmd(["go", "install", "."])


# ---------- Node ----------
def node_build(d, args, opts):
    if "build" in _node_scripts(d): return Cmd([_node_pm(d), "run", "build"], passthrough=["--"])
    if _local_bin(d, "tsc"):        return Cmd(["npx", "tsc"])
    return None

def node_run(d, args, opts):
    sc = _node_scripts(d)
    for name in ("start", "dev", "serve"):
        if name in sc:
            return Cmd([_node_pm(d), "run", name], passthrough=["--"])
    pkg = _read_json(d / "package.json") or {}
    if pkg.get("main") and (d / pkg["main"]).exists():
        return Cmd(["node", pkg["main"]])
    if (d / "index.js").exists(): return Cmd(["node", "index.js"])
    return None

def node_test(d, args, opts):
    if "test" in _node_scripts(d): return Cmd([_node_pm(d), "test"], passthrough=["--"])
    return None

def node_clean(d, args, opts):
    if "clean" in _node_scripts(d): return Cmd([_node_pm(d), "run", "clean"], passthrough=["--"])
    return Cmd(["rm", "-rf", "node_modules", "dist", "build", ".next"])

def node_deps(d, args, opts):
    pm = _node_pm(d)
    return Cmd([pm, "install"])

def node_fmt(d, args, opts):
    if "format" in _node_scripts(d): return Cmd([_node_pm(d), "run", "format"], passthrough=["--"])
    if _local_bin(d, "prettier"):    return Cmd(["npx", "prettier", "--write", "."])
    return None

def node_lint(d, args, opts):
    if "lint" in _node_scripts(d): return Cmd([_node_pm(d), "run", "lint"], passthrough=["--"])
    if _local_bin(d, "eslint"):    return Cmd(["npx", "eslint", "."])
    return None

def node_check(d, args, opts):
    if (d / "tsconfig.json").exists(): return Cmd(["npx", "tsc", "--noEmit"])
    return None

def node_doc(d, args, opts):
    if _local_bin(d, "typedoc"): return Cmd(["npx", "typedoc"])
    if _local_bin(d, "jsdoc"):   return Cmd(["npx", "jsdoc", "-r", "src"])
    return None

def node_bench(d, args, opts):
    if _local_bin(d, "vitest"): return Cmd(["npx", "vitest", "bench"])
    return None

def node_pack(d, args, opts):    return Cmd([_node_pm(d), "pack"])
def node_publish(d, args, opts): return Cmd([_node_pm(d), "publish"])
def node_outdated(d, args, opts):return Cmd([_node_pm(d), "outdated"])
def node_audit(d, args, opts):   return Cmd([_node_pm(d), "audit"])
def node_tree(d, args, opts):    return Cmd([_node_pm(d), "ls"])
def node_freeze(d, args, opts):  return Cmd([_node_pm(d), "ls", "--json"])
def node_version(d, args, opts): return Cmd("node --version && npm --version", shell=True)

def node_get(d, args, opts):
    pm = _node_pm(d)
    if opts.get("global_"):
        return Cmd([pm, "install", "-g"]
                   + [s.name + (f"@{s.version}" if s.version else "")
                      for s in _parse_specs(args)]) if args else None
    if opts.get("update"):
        return Cmd([pm, "update"] + args) if args else Cmd([pm, "update"])
    argv = [pm, "install"]
    if opts.get("dev"):   argv.append("-D")
    if opts.get("exact"): argv.append("--save-exact")
    argv += [s.name + (f"@{s.version}" if s.version else "") for s in _parse_specs(args)]
    return Cmd(argv) if args else None

def node_remove(d, args, opts):
    return Cmd([_node_pm(d), "uninstall"] + args) if args else None

def node_search(d, args, opts):
    return Cmd([_node_pm(d), "search"] + args) if args else None

def node_install_local(d, args, opts):
    return Cmd([_node_pm(d), "link"])


# ---------- Python ----------
PY_CLEAN = r"""
import os, glob, shutil
for p in (glob.glob('**/__pycache__', recursive=True)
          + glob.glob('**/*.egg-info', recursive=True)
          + ['build', 'dist', '.pytest_cache', '.mypy_cache', '.ruff_cache']):
    if os.path.isdir(p): shutil.rmtree(p, ignore_errors=True)
for p in glob.glob('**/*.pyc', recursive=True):
    try: os.remove(p)
    except OSError: pass
""".strip()

def py_build(d, args, opts):
    if not ((d / "pyproject.toml").exists() or (d / "setup.py").exists()): return None
    if _module_available("build"): return Cmd([sys.executable, "-m", "build"])
    if (d / "setup.py").exists():
        return Cmd([sys.executable, "setup.py", "bdist_wheel"])
    return Cmd([sys.executable, "-m", "pip", "wheel", "--no-deps", "-w", "dist", "."])

def py_run(d, args, opts):
    if (d / "main.py").exists():    return Cmd([sys.executable, "main.py"])
    if (d / "__main__.py").exists(): return Cmd([sys.executable, "."])
    mod = d.name.replace("-", "_")
    if (d / mod / "__main__.py").exists(): return Cmd([sys.executable, "-m", mod])
    return None

def py_test(d, args, opts):
    if shutil.which("pytest"): return Cmd(["pytest"])
    return Cmd([sys.executable, "-m", "unittest", "discover"])

def py_clean(d, args, opts): return Cmd([sys.executable, "-c", PY_CLEAN])

def py_deps(d, args, opts):
    pm, base = _py_pm(d)
    if (d / "pyproject.toml").exists():
        return Cmd(base + ["install", "-e", "."])
    if (d / "requirements.txt").exists():
        return Cmd(base + ["install", "-r", "requirements.txt"])
    return None

def py_fmt(d, args, opts):
    if shutil.which("ruff"):  return Cmd(["ruff", "format", "."])
    if shutil.which("black"): return Cmd(["black", "."])
    return None

def py_lint(d, args, opts):
    if shutil.which("ruff"):   return Cmd(["ruff", "check", "."])
    if shutil.which("flake8"): return Cmd(["flake8"])
    return None

def py_check(d, args, opts):
    if shutil.which("ruff"): return Cmd(["ruff", "check", "."])
    return Cmd([sys.executable, "-m", "compileall", "-q", "."])

def py_doc(d, args, opts):
    if shutil.which("pdoc"):         return Cmd(["pdoc", "./src"])
    if shutil.which("sphinx-build"): return Cmd(["sphinx-build", "-b", "html", "docs", "docs/_build"])
    return None

def py_bench(d, args, opts):
    if _module_available("pytest_benchmark"): return Cmd(["pytest", "--benchmark-only"])
    return None

def py_pack(d, args, opts): return py_build(d, args, opts)

def py_publish(d, args, opts):
    if shutil.which("twine"): return Cmd(["twine", "upload", "dist/*"])
    pm, base = _py_pm(d)
    if pm == "uv":     return Cmd(["uv", "publish"])
    if pm == "poetry": return Cmd(["poetry", "publish"])
    return None

def py_outdated(d, args, opts):
    pm, base = _py_pm(d)
    if pm == "uv":     return Cmd(["uv", "pip", "list", "--outdated"])
    if pm == "poetry": return Cmd(["poetry", "show", "--outdated"])
    if pm == "pdm":    return Cmd(["pdm", "list", "--outdated"])
    return Cmd(base + ["list", "--outdated"])

def py_audit(d, args, opts):
    if shutil.which("pip-audit"): return Cmd(["pip-audit"])
    return None

def py_tree(d, args, opts):
    if shutil.which("pipdeptree"): return Cmd(["pipdeptree"])
    pm, base = _py_pm(d)
    return Cmd(base + ["list"])

def py_freeze(d, args, opts):
    pm, base = _py_pm(d)
    if pm == "uv": return Cmd(["uv", "pip", "freeze"])
    return Cmd(base + ["freeze"])

def py_version(d, args, opts): return Cmd([sys.executable, "--version"])

def py_install_local(d, args, opts):
    pm, base = _py_pm(d)
    return Cmd(base + ["install", "-e", "."])

def py_get(d, args, opts):
    pm, base = _py_pm(d)
    specs = _parse_specs(args)
    if opts.get("global_"):
        if shutil.which("pipx"):
            return Cmd(["pipx", "install"]
                       + [s.name + (f"=={s.version}" if s.version else "") for s in specs])
        return Cmd([sys.executable, "-m", "pip", "install", "--user"]
                   + [s.name + (f"=={s.version}" if s.version else "") for s in specs])
    if opts.get("update"):
        if pm == "uv":     return Cmd(["uv", "lock", "--upgrade"])
        if pm == "poetry": return Cmd(["poetry", "update"] + args)
        if pm == "pdm":    return Cmd(["pdm", "update"] + args)
        if pm == "pipenv": return Cmd(["pipenv", "update"] + args)
        return Cmd(base + ["install", "--upgrade"] + args)
    targets = []
    for s in specs:
        if s.version:
            ver = f"=={s.version}" if opts.get("exact") else _pip_ver(s.version)
            targets.append(f"{s.name}{ver}")
        else:
            targets.append(s.name)
    if pm == "uv":
        argv = ["uv", "add"]
        if opts.get("dev"): argv.append("--dev")
        return Cmd(argv + targets) if targets else None
    if pm == "poetry":
        argv = ["poetry", "add"]
        if opts.get("dev"): argv += ["--group", "dev"]
        return Cmd(argv + targets) if targets else None
    if pm == "pdm":
        argv = ["pdm", "add"]
        if opts.get("dev"): argv.append("-d")
        return Cmd(argv + targets) if targets else None
    if pm == "pipenv":
        argv = ["pipenv", "install"]
        if opts.get("dev"): argv.append("--dev")
        return Cmd(argv + targets) if targets else None
    # 兜底 pip
    return Cmd(base + ["install"] + targets) if targets else None

def py_remove(d, args, opts):
    if not args: return None
    pm, base = _py_pm(d)
    if pm == "uv":     return Cmd(["uv", "remove"] + args)
    if pm == "poetry": return Cmd(["poetry", "remove"] + args)
    if pm == "pdm":    return Cmd(["pdm", "remove"] + args)
    return Cmd(base + ["uninstall", "-y"] + args)


# ---------- Java Maven ----------
def mvn_build(d, a, o):    return Cmd(["mvn", "-q", "-DskipTests", "package"])
def mvn_run(d, a, o):      return Cmd(["mvn", "-q", "exec:java"])
def mvn_test(d, a, o):     return Cmd(["mvn", "test"])
def mvn_clean(d, a, o):    return Cmd(["mvn", "clean"])
def mvn_deps(d, a, o):     return Cmd(["mvn", "-q", "dependency:resolve"])
def mvn_check(d, a, o):    return Cmd(["mvn", "-q", "validate"])
def mvn_doc(d, a, o):      return Cmd(["mvn", "-q", "javadoc:javadoc"])
def mvn_pack(d, a, o):     return Cmd(["mvn", "-q", "-DskipTests", "package"])
def mvn_publish(d, a, o):  return Cmd(["mvn", "deploy"])
def mvn_outdated(d, a, o): return Cmd(["mvn", "versions:display-dependency-updates"])
def mvn_tree(d, a, o):     return Cmd(["mvn", "dependency:tree"])
def mvn_freeze(d, a, o):   return Cmd(["mvn", "dependency:list"])
def mvn_version(d, a, o):  return Cmd(["mvn", "--version"])
def mvn_install_local(d, a, o): return Cmd(["mvn", "-q", "-DskipTests", "install"])

def mvn_audit(d, a, o):
    return Cmd(["mvn", "org.owasp:dependency-check-maven:check"])


# ---------- Java Gradle ----------
def gradle_build(d, a, o): return Cmd([_gradle(d), "build"])
def gradle_run(d, a, o):   return Cmd([_gradle(d), "run"])
def gradle_test(d, a, o):  return Cmd([_gradle(d), "test"])
def gradle_clean(d, a, o): return Cmd([_gradle(d), "clean"])
def gradle_deps(d, a, o):  return Cmd([_gradle(d), "dependencies"])
def gradle_check(d, a, o): return Cmd([_gradle(d), "check"])
def gradle_doc(d, a, o):   return Cmd([_gradle(d), "javadoc"])
def gradle_pack(d, a, o):  return Cmd([_gradle(d), "jar"])
def gradle_publish(d, a, o): return Cmd([_gradle(d), "publish"])
def gradle_tree(d, a, o):  return Cmd([_gradle(d), "dependencies"])
def gradle_version(d, a, o): return Cmd([_gradle(d), "--version"])
def gradle_install_local(d, a, o): return Cmd([_gradle(d), "publishToMavenLocal"])

def gradle_lint(d, a, o):
    content = ""
    for f in ("build.gradle", "build.gradle.kts"):
        if (d / f).exists():
            content = (d / f).read_text(errors="ignore"); break
    if "spotless" in content:
        return Cmd([_gradle(d), "spotlessCheck"])
    return Cmd([_gradle(d), "check"])


# ---------- .NET ----------
def dotnet_build(d, a, o):   return Cmd(["dotnet", "build"])
def dotnet_run(d, a, o):     return Cmd(["dotnet", "run"], passthrough=["--"])
def dotnet_test(d, a, o):    return Cmd(["dotnet", "test"])
def dotnet_clean(d, a, o):   return Cmd(["dotnet", "clean"])
def dotnet_deps(d, a, o):    return Cmd(["dotnet", "restore"])
def dotnet_fmt(d, a, o):     return Cmd(["dotnet", "format"])
def dotnet_check(d, a, o):   return Cmd(["dotnet", "build", "--no-restore"])
def dotnet_doc(d, a, o):     return Cmd(["dotnet", "build", "-p:GenerateDocumentationFile=true"])
def dotnet_pack(d, a, o):    return Cmd(["dotnet", "pack"])
def dotnet_publish(d, a, o): return Cmd("dotnet nuget push bin/Release/*.nupkg", shell=True)
def dotnet_outdated(d, a, o):return Cmd(["dotnet", "list", "package", "--outdated"])
def dotnet_audit(d, a, o):   return Cmd(["dotnet", "list", "package", "--vulnerable"])
def dotnet_tree(d, a, o):    return Cmd(["dotnet", "list", "package", "--include-transitive"])
def dotnet_freeze(d, a, o):  return Cmd(["dotnet", "list", "package"])
def dotnet_version(d, a, o): return Cmd(["dotnet", "--version"])

def dotnet_get(d, a, o):
    if o.get("global_"): return Cmd(["dotnet", "tool", "install", "-g"] + a) if a else None
    if o.get("update"):  return Cmd(["dotnet", "list", "package", "--outdated"])
    cmds = []
    for s in _parse_specs(a):
        argv = ["dotnet", "add", "package", s.name]
        if s.version: argv += ["--version", s.version]
        cmds.append(Cmd(argv))
    return cmds or None

def dotnet_remove(d, a, o):
    return Cmd(["dotnet", "remove", "package"] + a) if a else None

def dotnet_search(d, a, o):
    return Cmd(["dotnet", "package", "search"] + a) if a else None


# ---------- Ruby ----------
def ruby_run(d, a, o):
    if (d / "main.rb").exists(): return Cmd(["ruby", "main.rb"])
    if (d / "app.rb").exists():  return Cmd(["ruby", "app.rb"])
    return None

def ruby_test(d, a, o):
    if (d / "spec").is_dir(): return Cmd(["bundle", "exec", "rspec"])
    return Cmd(["bundle", "exec", "rake", "test"])

def ruby_deps(d, a, o):
    return Cmd(["bundle", "install"]) if (d / "Gemfile").exists() else None

def ruby_clean(d, a, o):
    return Cmd("rm -rf pkg *.gem .bundle && bundle clean --force", shell=True)

def ruby_check(d, a, o):
    return Cmd("for f in $(find . -name '*.rb' -not -path './vendor/*'); do ruby -c \"$f\" || exit 1; done", shell=True)

def ruby_pack(d, a, o):
    return Cmd("gem build *.gemspec", shell=True)

def ruby_publish(d, a, o):
    return Cmd("gem push *.gem", shell=True)

def ruby_freeze(d, a, o): return Cmd(["bundle", "list"])
def ruby_version(d, a, o): return Cmd("ruby --version && bundle --version", shell=True)

def ruby_get(d, a, o):
    if o.get("global_"):
        cmds = []
        for s in _parse_specs(a):
            argv = ["gem", "install", s.name]
            if s.version: argv += ["-v", s.version]
            cmds.append(Cmd(argv))
        return cmds or None
    if o.get("update"):
        return Cmd(["bundle", "update"] + a)
    cmds = []
    for s in _parse_specs(a):
        argv = ["bundle", "add", s.name]
        if s.version: argv += ["--version", s.version]
        if o.get("dev"): argv += ["--group", "development"]
        cmds.append(Cmd(argv))
    return cmds or None

def ruby_remove(d, a, o): return Cmd(["bundle", "remove"] + a) if a else None
def ruby_search(d, a, o): return Cmd(["gem", "search"] + a) if a else None


# ---------- PHP ----------
def php_run(d, a, o):  return Cmd(["php", "-S", "localhost:8000"])
def php_test(d, a, o):
    return Cmd(["vendor/bin/phpunit"]) if (d / "vendor/bin/phpunit").exists() else None
def php_deps(d, a, o):
    return Cmd(["composer", "install"]) if (d / "composer.json").exists() else None
def php_check(d, a, o):
    return Cmd("find . -name '*.php' -not -path './vendor/*' -exec php -l {} +", shell=True)
def php_build(d, a, o):
    scripts = (_read_json(d / "composer.json") or {}).get("scripts") or {}
    if "build" in scripts: return Cmd(["composer", "run-script", "build"])
    return Cmd("find . -name '*.php' -not -path './vendor/*' -exec php -l {} +", shell=True)
def php_freeze(d, a, o): return Cmd(["composer", "show"])
def php_version(d, a, o): return Cmd("php --version && composer --version", shell=True)

def php_get(d, a, o):
    argv = ["composer", "require"]
    if o.get("dev"): argv.append("--dev")
    argv += [s.name + (f":{s.version}" if s.version else "") for s in _parse_specs(a)]
    return Cmd(argv) if a else None

def php_remove(d, a, o): return Cmd(["composer", "remove"] + a) if a else None
def php_search(d, a, o): return Cmd(["composer", "search"] + a) if a else None


# ---------- CMake / Make ----------
def cmake_build(d, a, o): return Cmd("cmake -S . -B build && cmake --build build --parallel", shell=True)
def cmake_test(d, a, o):  return Cmd("ctest --test-dir build --output-on-failure", shell=True)
def cmake_clean(d, a, o):
    return Cmd("cmake --build build --target clean", shell=True) if (d / "build").exists() \
           else Cmd("rm -rf build", shell=True)
def cmake_deps(d, a, o): return Cmd("cmake -S . -B build", shell=True)

def make_build(d, a, o): return Cmd(["make"])
def make_run(d, a, o):   return Cmd(["make", "run"])
def make_test(d, a, o):  return Cmd(["make", "test"])
def make_clean(d, a, o): return Cmd(["make", "clean"])


# ==========================================================================
# 适配器注册表
# ==========================================================================

def _acts(**kw) -> dict[str, ActionSpec]:
    return kw


ADAPTERS: list[Adapter] = [
    Adapter("rust", detect_rust, {
        "build":   ActionSpec(rust_build,   rust_translate),
        "run":     ActionSpec(rust_run,     rust_translate),
        "test":    ActionSpec(rust_test,    rust_translate),
        "clean":   ActionSpec(rust_clean,   rust_translate,   arg_mode="none"),
        "deps":    ActionSpec(rust_deps,    rust_translate,   arg_mode="none"),
        "fmt":     ActionSpec(rust_fmt,     rust_translate),
        "lint":    ActionSpec(rust_lint,    rust_translate),
        "check":   ActionSpec(rust_check,   rust_translate),
        "doc":     ActionSpec(rust_doc,     rust_translate),
        "bench":   ActionSpec(rust_bench,   rust_translate),
        "pack":    ActionSpec(rust_pack,    rust_translate),
        "publish": ActionSpec(rust_publish, rust_translate),
        "outdated":ActionSpec(rust_outdated,rust_translate),
        "audit":   ActionSpec(rust_audit,   rust_translate),
        "tree":    ActionSpec(rust_tree,    rust_translate),
        "freeze":  ActionSpec(rust_freeze,  rust_translate,   arg_mode="none"),
        "version": ActionSpec(rust_version, rust_translate,   arg_mode="none"),
        "install-local": ActionSpec(rust_install_local, rust_translate, arg_mode="none"),
        "get":     ActionSpec(rust_get,     rust_translate,   arg_mode="positional"),
        "remove":  ActionSpec(rust_remove,  rust_translate,   arg_mode="positional"),
        "search":  ActionSpec(rust_search,  rust_translate,   arg_mode="positional"),
    }),
    Adapter("go", detect_go, {
        "build":   ActionSpec(go_build,   go_translate),
        "run":     ActionSpec(go_run,     go_translate),
        "test":    ActionSpec(go_test,    go_translate),
        "clean":   ActionSpec(go_clean,   go_translate,   arg_mode="none"),
        "deps":    ActionSpec(go_deps,    go_translate,   arg_mode="none"),
        "fmt":     ActionSpec(go_fmt,     go_translate),
        "lint":    ActionSpec(go_lint,    go_translate),
        "check":   ActionSpec(go_check,   go_translate),
        "doc":     ActionSpec(go_doc,     go_translate),
        "bench":   ActionSpec(go_bench,   go_translate),
        "outdated":ActionSpec(go_outdated,go_translate),
        "audit":   ActionSpec(go_audit,   go_translate),
        "tree":    ActionSpec(go_tree,    go_translate),
        "freeze":  ActionSpec(go_freeze,  go_translate,   arg_mode="none"),
        "version": ActionSpec(go_version, go_translate,   arg_mode="none"),
        "install-local": ActionSpec(go_install_local, go_translate, arg_mode="none"),
        "get":     ActionSpec(go_get,     go_translate,   arg_mode="positional"),
        "remove":  ActionSpec(go_remove,  go_translate,   arg_mode="positional"),
    }),
    Adapter("node", detect_node, {
        "build":   ActionSpec(node_build,   node_translate),
        "run":     ActionSpec(node_run,     node_translate),
        "test":    ActionSpec(node_test,    node_translate),
        "clean":   ActionSpec(node_clean,   node_translate,   arg_mode="none"),
        "deps":    ActionSpec(node_deps,    node_translate,   arg_mode="none"),
        "fmt":     ActionSpec(node_fmt,     node_translate),
        "lint":    ActionSpec(node_lint,    node_translate),
        "check":   ActionSpec(node_check,   node_translate),
        "doc":     ActionSpec(node_doc,     node_translate),
        "bench":   ActionSpec(node_bench,   node_translate),
        "pack":    ActionSpec(node_pack,    node_translate),
        "publish": ActionSpec(node_publish, node_translate),
        "outdated":ActionSpec(node_outdated,node_translate),
        "audit":   ActionSpec(node_audit,   node_translate),
        "tree":    ActionSpec(node_tree,    node_translate),
        "freeze":  ActionSpec(node_freeze,  node_translate,   arg_mode="none"),
        "version": ActionSpec(node_version, node_translate,   arg_mode="none"),
        "install-local": ActionSpec(node_install_local, node_translate, arg_mode="none"),
        "get":     ActionSpec(node_get,     node_translate,   arg_mode="positional"),
        "remove":  ActionSpec(node_remove,  node_translate,   arg_mode="positional"),
        "search":  ActionSpec(node_search,  node_translate,   arg_mode="positional"),
    }),
    Adapter("python", detect_python, {
        "build":   ActionSpec(py_build,   py_translate),
        "run":     ActionSpec(py_run,     py_translate),
        "test":    ActionSpec(py_test,    py_translate),
        "clean":   ActionSpec(py_clean,   py_translate,   arg_mode="none"),
        "deps":    ActionSpec(py_deps,    py_translate,   arg_mode="none"),
        "fmt":     ActionSpec(py_fmt,     py_translate),
        "lint":    ActionSpec(py_lint,    py_translate),
        "check":   ActionSpec(py_check,   py_translate),
        "doc":     ActionSpec(py_doc,     py_translate),
        "bench":   ActionSpec(py_bench,   py_translate),
        "pack":    ActionSpec(py_pack,    py_translate),
        "publish": ActionSpec(py_publish, py_translate),
        "outdated":ActionSpec(py_outdated,py_translate),
        "audit":   ActionSpec(py_audit,   py_translate),
        "tree":    ActionSpec(py_tree,    py_translate),
        "freeze":  ActionSpec(py_freeze,  py_translate,   arg_mode="none"),
        "version": ActionSpec(py_version, py_translate,   arg_mode="none"),
        "install-local": ActionSpec(py_install_local, py_translate, arg_mode="none"),
        "get":     ActionSpec(py_get,     py_translate,   arg_mode="positional"),
        "remove":  ActionSpec(py_remove,  py_translate,   arg_mode="positional"),
    }),
    Adapter("java-maven", detect_java_maven, {
        "build":   ActionSpec(mvn_build,   mvn_translate),
        "run":     ActionSpec(mvn_run,     mvn_translate),
        "test":    ActionSpec(mvn_test,    mvn_translate),
        "clean":   ActionSpec(mvn_clean,   mvn_translate,   arg_mode="none"),
        "deps":    ActionSpec(mvn_deps,    mvn_translate,   arg_mode="none"),
        "check":   ActionSpec(mvn_check,   mvn_translate),
        "doc":     ActionSpec(mvn_doc,     mvn_translate),
        "pack":    ActionSpec(mvn_pack,    mvn_translate),
        "publish": ActionSpec(mvn_publish, mvn_translate),
        "outdated":ActionSpec(mvn_outdated,mvn_translate),
        "audit":   ActionSpec(mvn_audit,   mvn_translate),
        "tree":    ActionSpec(mvn_tree,    mvn_translate),
        "freeze":  ActionSpec(mvn_freeze,  mvn_translate,   arg_mode="none"),
        "version": ActionSpec(mvn_version, mvn_translate,   arg_mode="none"),
        "install-local": ActionSpec(mvn_install_local, mvn_translate, arg_mode="none"),
    }),
    Adapter("java-gradle", detect_java_gradle, {
        "build":   ActionSpec(gradle_build,   gradle_translate),
        "run":     ActionSpec(gradle_run,     gradle_translate),
        "test":    ActionSpec(gradle_test,    gradle_translate),
        "clean":   ActionSpec(gradle_clean,   gradle_translate,   arg_mode="none"),
        "deps":    ActionSpec(gradle_deps,    gradle_translate,   arg_mode="none"),
        "lint":    ActionSpec(gradle_lint,    gradle_translate),
        "check":   ActionSpec(gradle_check,   gradle_translate),
        "doc":     ActionSpec(gradle_doc,     gradle_translate),
        "pack":    ActionSpec(gradle_pack,    gradle_translate),
        "publish": ActionSpec(gradle_publish, gradle_translate),
        "tree":    ActionSpec(gradle_tree,    gradle_translate),
        "version": ActionSpec(gradle_version, gradle_translate,   arg_mode="none"),
        "install-local": ActionSpec(gradle_install_local, gradle_translate, arg_mode="none"),
    }),
    Adapter("dotnet", detect_dotnet, {
        "build":   ActionSpec(dotnet_build,   dotnet_translate),
        "run":     ActionSpec(dotnet_run,     dotnet_translate),
        "test":    ActionSpec(dotnet_test,    dotnet_translate),
        "clean":   ActionSpec(dotnet_clean,   dotnet_translate,   arg_mode="none"),
        "deps":    ActionSpec(dotnet_deps,    dotnet_translate,   arg_mode="none"),
        "fmt":     ActionSpec(dotnet_fmt,     dotnet_translate),
        "check":   ActionSpec(dotnet_check,   dotnet_translate),
        "doc":     ActionSpec(dotnet_doc,     dotnet_translate),
        "pack":    ActionSpec(dotnet_pack,    dotnet_translate),
        "publish": ActionSpec(dotnet_publish, dotnet_translate),
        "outdated":ActionSpec(dotnet_outdated,dotnet_translate),
        "audit":   ActionSpec(dotnet_audit,   dotnet_translate),
        "tree":    ActionSpec(dotnet_tree,    dotnet_translate),
        "freeze":  ActionSpec(dotnet_freeze,  dotnet_translate,   arg_mode="none"),
        "version": ActionSpec(dotnet_version, dotnet_translate,   arg_mode="none"),
        "get":     ActionSpec(dotnet_get,     dotnet_translate,   arg_mode="positional"),
        "remove":  ActionSpec(dotnet_remove,  dotnet_translate,   arg_mode="positional"),
        "search":  ActionSpec(dotnet_search,  dotnet_translate,   arg_mode="positional"),
    }),
    Adapter("ruby", detect_ruby, {
        "run":     ActionSpec(ruby_run,     null_translate),
        "test":    ActionSpec(ruby_test,    null_translate),
        "clean":   ActionSpec(ruby_clean,   null_translate,   arg_mode="none"),
        "deps":    ActionSpec(ruby_deps,    null_translate,   arg_mode="none"),
        "check":   ActionSpec(ruby_check,   null_translate),
        "pack":    ActionSpec(ruby_pack,    null_translate),
        "publish": ActionSpec(ruby_publish, null_translate),
        "freeze":  ActionSpec(ruby_freeze,  null_translate,   arg_mode="none"),
        "version": ActionSpec(ruby_version, null_translate,   arg_mode="none"),
        "get":     ActionSpec(ruby_get,     null_translate,   arg_mode="positional"),
        "remove":  ActionSpec(ruby_remove,  null_translate,   arg_mode="positional"),
        "search":  ActionSpec(ruby_search,  null_translate,   arg_mode="positional"),
    }),
    Adapter("php", detect_php, {
        "build":   ActionSpec(php_build,   null_translate),
        "run":     ActionSpec(php_run,     null_translate),
        "test":    ActionSpec(php_test,    null_translate),
        "deps":    ActionSpec(php_deps,    null_translate,   arg_mode="none"),
        "check":   ActionSpec(php_check,   null_translate),
        "freeze":  ActionSpec(php_freeze,  null_translate,   arg_mode="none"),
        "version": ActionSpec(php_version, null_translate,   arg_mode="none"),
        "get":     ActionSpec(php_get,     null_translate,   arg_mode="positional"),
        "remove":  ActionSpec(php_remove,  null_translate,   arg_mode="positional"),
        "search":  ActionSpec(php_search,  null_translate,   arg_mode="positional"),
    }),
    Adapter("cmake", detect_cmake, {
        "build":   ActionSpec(cmake_build, null_translate, arg_mode="none"),
        "test":    ActionSpec(cmake_test,  null_translate, arg_mode="none"),
        "clean":   ActionSpec(cmake_clean, null_translate, arg_mode="none"),
        "deps":    ActionSpec(cmake_deps,  null_translate, arg_mode="none"),
    }),
    Adapter("make", detect_make, {
        "build":   ActionSpec(make_build, null_translate, arg_mode="none"),
        "run":     ActionSpec(make_run,   null_translate, arg_mode="none"),
        "test":    ActionSpec(make_test,  null_translate, arg_mode="none"),
        "clean":   ActionSpec(make_clean, null_translate, arg_mode="none"),
    }),
]

MIN_SCORE = 5
STRONG_SCORE = 100


# ==========================================================================
# 包规范解析
# ==========================================================================

@dataclass
class PkgSpec:
    name: str
    version: Optional[str] = None


def _parse_specs(args: list[str]) -> list[PkgSpec]:
    out = []
    for s in args:
        if "@" not in s or s.startswith("@"):
            out.append(PkgSpec(s))
        else:
            name, _, ver = s.partition("@")
            out.append(PkgSpec(name, ver or None))
    return out


def _pip_ver(v: str) -> str:
    v = v.strip()
    if v.startswith("^"):
        parts = v[1:].split(".")
        try:
            major = int(parts[0])
            if major == 0 and len(parts) >= 2:
                upper = f"0.{int(parts[1]) + 1}.0"
            else:
                upper = f"{major + 1}.0.0"
            return f">={v[1:]},<{upper}"
        except (ValueError, IndexError):
            return f">={v[1:]}"
    if v.startswith("~"):
        parts = v[1:].split(".")
        if len(parts) >= 2:
            try:
                return f">={v[1:]},<{int(parts[0])}.{int(parts[1]) + 1}.0"
            except ValueError:
                pass
    if any(op in v for op in (">=", "<=", "==", "!=", "~=", "<", ">")):
        return v
    return f"=={v}"


GO_VER_RE = re.compile(r"^(v\d+\.\d+\.\d+(-[^/]*)?|latest|master|main|[\w.-]+/[\w.-]+)$")

def _go_ver_ok(v: Optional[str]) -> bool:
    return v is None or bool(GO_VER_RE.match(v))


# ==========================================================================
# 进程管理（进程组 + 信号 + PDEATHSIG + atexit）
# ==========================================================================

_active: dict[int, subprocess.Popen] = {}
_active_lock = threading.RLock()
_cleaning = False
_handlers_installed = False


def _linux_pdeathsig(sig: int = signal.SIGKILL):
    def _set():
        try:
            libc = ctypes.CDLL("libc.so.6", use_errno=True)
            libc.prctl(1, sig, 0, 0, 0)
        except Exception:
            pass
    return _set


def _spawn(argv: Union[list[str], str], shell: bool, cwd: Path,
           env: Optional[dict]) -> subprocess.Popen:
    kwargs: dict = dict(
        shell=shell, cwd=str(cwd), env=env,
        stdin=None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        bufsize=0,
    )
    if not IS_WINDOWS:
        kwargs["start_new_session"] = True
        if IS_LINUX:
            kwargs["preexec_fn"] = _linux_pdeathsig(signal.SIGKILL)
    else:
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP

    p = subprocess.Popen(argv, **kwargs)
    with _active_lock:
        _active[p.pid] = p
    return p


def _killpg(p: subprocess.Popen, sig: int) -> None:
    if p.poll() is not None:
        return
    try:
        if IS_WINDOWS:
            p.send_signal(sig)
        else:
            os.killpg(p.pid, sig)
    except (ProcessLookupError, PermissionError, OSError):
        pass


def _term_all(grace: float = 3.0, reason: str = "") -> None:
    global _cleaning
    with _active_lock:
        if _cleaning:
            return
        _cleaning = True
        procs = list(_active.values())
    if not procs:
        return
    if reason:
        sys.stderr.write(f"\n{reason}，正在清理 {len(procs)} 个进程…\n")
        sys.stderr.flush()
    for p in procs:
        _killpg(p, signal.SIGTERM)
    deadline = time.time() + grace
    while time.time() < deadline:
        if all(p.poll() is not None for p in procs):
            break
        time.sleep(0.05)
    for p in procs:
        if p.poll() is None:
            _killpg(p, signal.SIGKILL)


def _sig_exit(signum, frame):
    name = signal.Signals(signum).name
    _term_all(grace=3.0, reason=f"收到 {name}")
    sys.exit(128 + signum)


def _install_handlers() -> None:
    global _handlers_installed
    if _handlers_installed:
        return
    _handlers_installed = True
    for name in ("SIGINT", "SIGTERM", "SIGQUIT", "SIGHUP"):
        sig = getattr(signal, name, None)
        if sig is None:
            continue
        try:
            signal.signal(sig, _sig_exit)
        except (OSError, ValueError):
            pass


atexit.register(lambda: _term_all(grace=1.0))


# ==========================================================================
# 输出
# ==========================================================================

@dataclass
class OutCfg:
    mode: str = "auto"
    color: str = "auto"
    quiet: bool = False
    prefix: bytes = b""


def _want_color(cfg: OutCfg) -> bool:
    if cfg.color == "always": return True
    if cfg.color == "never":  return False
    return sys.stderr.isatty() and os.environ.get("NO_COLOR") is None


def _child_env(cfg: OutCfg, overrides: Optional[list[str]]) -> dict:
    env = os.environ.copy()
    if _want_color(cfg):
        env.update({"FORCE_COLOR": "1", "CLICOLOR_FORCE": "1",
                    "CARGO_TERM_COLOR": "always", "PY_COLORS": "1", "CLICOLOR": "1"})
        env.pop("NO_COLOR", None)
    else:
        env.update({"FORCE_COLOR": "0", "CARGO_TERM_COLOR": "never",
                    "CLICOLOR_FORCE": "0", "PY_COLORS": "0"})
        env.setdefault("NO_COLOR", "1")
    for kv in (overrides or []):
        k, _, v = kv.partition("=")
        if k: env[k] = v
    return env


def _normalize_line(raw: bytes) -> bytes:
    if b"\r" not in raw:
        return raw
    if len(raw) > 64 * 1024:
        return raw.replace(b"\r\n", b"\n")
    if b"\r\n" in raw:
        raw = raw.replace(b"\r\n", b"\n")
    if b"\r" not in raw:
        return raw
    parts = raw.split(b"\r")
    for seg in reversed(parts):
        if seg.strip():
            return seg
    return b""


def _run_command(argv: Union[list[str], str], shell: bool, cwd: Path,
                 cfg: OutCfg, env_overrides: Optional[list[str]]) -> tuple[int, Optional[str]]:
    _install_handlers()
    env = _child_env(cfg, env_overrides)

    if cfg.mode == "passthrough":
        try:
            p = subprocess.Popen(argv, cwd=str(cwd), env=env, shell=shell,
                                 stdin=sys.stdin, stdout=sys.stdout, stderr=sys.stderr)
        except FileNotFoundError as e:
            return 127, f"命令不存在: {e.filename}"
        with _active_lock:
            _active[p.pid] = p
        try:
            return p.wait(), None
        finally:
            with _active_lock:
                _active.pop(p.pid, None)

    # prefix 模式
    try:
        p = _spawn(argv, shell, cwd, env)
    except FileNotFoundError as e:
        return 127, f"命令不存在: {e.filename}"

    def pump(pipe, is_err: bool):
        for raw in iter(pipe.readline, b""):
            if not raw:
                break
            line = _normalize_line(raw)
            if not line.strip():
                continue
            if cfg.quiet and not is_err:
                continue
            if not line.endswith(b"\n"):
                line += b"\n"
            prefix = cfg.prefix
            if is_err and _want_color(cfg):
                prefix = prefix + b"\x1b[33m!\x1b[0m "
            elif is_err:
                prefix = prefix + b"! "
            try:
                sys.stderr.buffer.write(prefix + line)
                sys.stderr.buffer.flush()
            except (BrokenPipeError, OSError):
                return

    t_out = threading.Thread(target=pump, args=(p.stdout, False), daemon=False)
    t_err = threading.Thread(target=pump, args=(p.stderr, True),  daemon=False)
    t_out.start(); t_err.start()

    try:
        code = p.wait()
    finally:
        t_out.join(timeout=2)
        t_err.join(timeout=2)
        with _active_lock:
            _active.pop(p.pid, None)

    return code, None


def _decide_mode(user: str, n_ws: int) -> str:
    if user != "auto":
        return user
    if n_ws == 1 and sys.stderr.isatty():
        return "passthrough"
    return "prefix"


# ==========================================================================
# Git 集成
# ==========================================================================

def _git(root: Path, *args: str) -> Optional[list[str]]:
    try:
        r = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True,
                           timeout=10, check=False)
        if r.returncode != 0:
            return None
        return [l for l in r.stdout.splitlines() if l]
    except (FileNotFoundError, subprocess.TimeoutExpired, OSError):
        return None


def git_repo_root(start: Path) -> Optional[Path]:
    out = _git(start, "rev-parse", "--show-toplevel")
    return Path(out[0]) if out else None


def git_changed(root: Path, since: Optional[str] = None,
                staged: bool = False, unstaged: bool = False) -> Optional[list[Path]]:
    if staged and unstaged:
        args = ["diff", "--name-only", "HEAD"]
    elif staged:
        args = ["diff", "--name-only", "--cached"]
    elif unstaged:
        args = ["diff", "--name-only"]
    else:
        args = ["diff", "--name-only", since or "HEAD"]
    changed = _git(root, *args) or []
    if not staged and not since:
        untracked = _git(root, "ls-files", "--others", "--exclude-standard") or []
        changed += untracked
    return [root / f for f in changed]


def filter_by_changed(workspaces: list[Workspace], changed: list[Path]) -> list[Workspace]:
    if not changed:
        return []
    out = []
    for ws in workspaces:
        ws_path = ws.path.resolve()
        for f in changed:
            try:
                fp = f.resolve()
            except OSError:
                continue
            if fp == ws_path or ws_path in fp.parents:
                out.append(ws); break
    return out


# ==========================================================================
# Workspace 发现
# ==========================================================================

def _detect_one(root: Path, depth: int) -> list[tuple[Adapter, int, list[str]]]:
    det = Detector(root, depth)
    out = []
    for ad in ADAPTERS:
        try:
            score, reasons = ad.detect(det)
        except Exception:
            continue
        if score >= MIN_SCORE:
            out.append((ad, score, reasons))
    out.sort(key=lambda x: -x[1])
    return out


def discover_workspaces(root: Path, max_depth: int = 3, sub_depth: int = 2) -> list[Workspace]:
    root_dets = _detect_one(root, max_depth)
    strong = [(ad, s, r) for (ad, s, r) in root_dets if s >= STRONG_SCORE]
    if strong:
        return [Workspace(root, ad, s, r, ".") for (ad, s, r) in strong]

    workspaces: list[Workspace] = []
    try:
        for sub in sorted(root.iterdir()):
            if not sub.is_dir() or sub.name.startswith(".") or sub.name in IGNORE_DIRS:
                continue
            sub_dets = _detect_one(sub, sub_depth)
            if sub_dets:
                ad, s, r = sub_dets[0]
                workspaces.append(Workspace(sub, ad, s, r, str(sub.relative_to(root))))
    except OSError:
        pass
    if workspaces:
        return workspaces
    if root_dets:
        ad, s, r = root_dets[0]
        return [Workspace(root, ad, s, r, ".")]
    return []


def _matches_only(ws: Workspace, patterns: list[str]) -> bool:
    for p in patterns:
        if p.lower() == ws.adapter.name.lower(): return True
        if fnmatch.fnmatch(ws.rel, p) or fnmatch.fnmatch(ws.rel, p + "/*"): return True
        if p in ws.rel: return True
    return False


# ==========================================================================
# init
# ==========================================================================

@dataclass
class InitPlan:
    argv: Optional[list[str]] = None
    files: dict[str, str] = field(default_factory=dict)
    gitignore: list[str] = field(default_factory=list)
    post_hint: str = ""


def _sanitize_name(raw: str, lang: str) -> str:
    s = (raw or "app").strip()
    if lang == "rust":
        s = re.sub(r"[^a-zA-Z0-9_]", "_", s).lower()
        return ("_" + s) if s[:1].isdigit() else s
    if lang == "node":
        s = re.sub(r"[^a-z0-9._-]", "-", s.lower())
        return s.lstrip("._-") or "app"
    if lang == "python":
        s = re.sub(r"[^a-z0-9_]", "_", s.lower())
        return ("_" + s) if s[:1].isdigit() else s
    if lang == "dotnet":
        s = re.sub(r"[^a-zA-Z0-9_]", "", s)
        return ("N" + s) if s[:1].isdigit() else (s or "App")
    return s


def _plan_init(lang: str, d: Path, name: str, template: str, vcs: str) -> InitPlan:
    if lang == "rust":
        vcs_flag = ["--vcs", vcs] if vcs in ("none", "git") else []
        if template == "bin":
            return InitPlan(argv=["cargo", "init", "--name", name] + vcs_flag, post_hint="multi run")
        if template == "lib":
            return InitPlan(argv=["cargo", "init", "--name", name, "--lib"] + vcs_flag)
        if template == "empty":
            return InitPlan(files={
                "Cargo.toml": f'[package]\nname = "{name}"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n',
                "src/lib.rs": "",
            })
        raise ValueError(f"rust 不支持模板: {template}")

    if lang == "go":
        mod = name if "/" in name else f"example.com/{name}"
        plan = InitPlan(argv=["go", "mod", "init", mod])
        if template == "bin":
            plan.files["main.go"] = 'package main\n\nimport "fmt"\n\nfunc main() {\n\tfmt.Println("hello")\n}\n'
            plan.post_hint = "multi run"
        elif template == "lib":
            pkg = re.sub(r"[^a-z0-9]", "", mod.split("/")[-1].lower()) or "lib"
            plan.files[f"{pkg}.go"] = f"package {pkg}\n"
        elif template != "empty":
            raise ValueError(f"go 不支持模板: {template}")
        return plan

    if lang == "node":
        pkg = {"name": name, "version": "0.1.0", "private": True, "type": "module",
               "scripts": {"start": "node src/index.js", "test": "node --test"}}
        plan = InitPlan()
        if template == "bin":
            pkg["main"] = "src/index.js"
            plan.files["src/index.js"] = 'console.log("hello");\n'
            plan.post_hint = "multi deps && multi run"
        elif template == "lib":
            pkg["main"] = "src/index.js"
            pkg["exports"] = "./src/index.js"
            plan.files["src/index.js"] = "export function hello() { return 'hello'; }\n"
        elif template == "web":
            plan.argv = ["npm", "create", "vite@latest", name, "--", "--template", "vanilla"]
            plan.post_hint = f"cd {name} && multi run"
            return plan
        elif template != "empty":
            raise ValueError(f"node 不支持模板: {template}")
        plan.files["package.json"] = json.dumps(pkg, indent=2, ensure_ascii=False) + "\n"
        plan.gitignore = ["node_modules/", "dist/"]
        return plan

    if lang == "python":
        plan = InitPlan()
        pyproj = f'[project]\nname = "{name}"\nversion = "0.1.0"\nrequires-python = ">=3.9"\n'
        if template == "bin":
            pyproj += f'\n[project.scripts]\n{name} = "{name}.__main__:main"\n'
            plan.files[f"src/{name}/__init__.py"] = ""
            plan.files[f"src/{name}/__main__.py"] = (
                "def main() -> None:\n    print('hello')\n\n"
                "if __name__ == '__main__':\n    main()\n"
            )
            plan.post_hint = "multi deps && multi run"
        elif template == "lib":
            plan.files[f"src/{name}/__init__.py"] = 'def hello() -> str:\n    return "hello"\n'
        elif template != "empty":
            raise ValueError(f"python 不支持模板: {template}")
        pyproj += ('\n[build-system]\nrequires = ["setuptools>=61"]\n'
                   'build-backend = "setuptools.build_meta"\n\n'
                   '[tool.setuptools.packages.find]\nwhere = ["src"]\n')
        plan.files["pyproject.toml"] = pyproj
        plan.gitignore = ["__pycache__/", "*.egg-info/", "dist/", "build/", ".venv/"]
        return plan

    if lang == "dotnet":
        tpl = {"bin": "console", "lib": "classlib", "empty": "console"}.get(template)
        if not tpl: raise ValueError(f"dotnet 不支持模板: {template}")
        return InitPlan(argv=["dotnet", "new", tpl, "-n", name, "-o", "."],
                        post_hint="multi run" if template == "bin" else "multi build")

    if lang == "java-maven":
        pom = ('<?xml version="1.0" encoding="UTF-8"?>\n'
               '<project xmlns="http://maven.apache.org/POM/4.0.0">\n'
               '  <modelVersion>4.0.0</modelVersion>\n'
               '  <groupId>com.example</groupId>\n'
               f'  <artifactId>{name}</artifactId>\n'
               '  <version>0.1.0-SNAPSHOT</version>\n'
               '  <properties>\n'
               '    <maven.compiler.source>17</maven.compiler.source>\n'
               '    <maven.compiler.target>17</maven.compiler.target>\n'
               '    <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>\n'
               '  </properties>\n'
               '</project>\n')
        plan = InitPlan(files={"pom.xml": pom})
        if template == "bin":
            cls = name.capitalize()
            plan.files[f"src/main/java/com/example/{cls}App.java"] = (
                f"package com.example;\n\npublic class {cls}App {{\n"
                f"    public static void main(String[] args) {{\n"
                f'        System.out.println("hello");\n    }}\n}}\n'
            )
        plan.gitignore = ["target/"]
        return plan

    if lang == "java-gradle":
        build = ('plugins {\n    id "java"\n    id "application"\n}\n\n'
                 'application { mainClass = "com.example.Main" }\n'
                 'repositories { mavenCentral() }\n'
                 'dependencies {\n    testImplementation "org.junit.jupiter:junit-jupiter:5.10.0"\n}\n'
                 'test { useJUnitPlatform() }\n')
        plan = InitPlan(files={"build.gradle": build,
                               "settings.gradle": f'rootProject.name = "{name}"\n'})
        if template == "bin":
            plan.files["src/main/java/com/example/Main.java"] = (
                'package com.example;\n\npublic class Main {\n'
                '    public static void main(String[] args) {\n'
                '        System.out.println("hello");\n    }\n}\n'
            )
        plan.gitignore = [".gradle/", "build/"]
        return plan

    if lang == "ruby":
        plan = InitPlan(files={"Gemfile": 'source "https://rubygems.org"\n'})
        if template == "bin":
            plan.files["main.rb"] = 'puts "hello"\n'
        elif template == "lib":
            plan.files[f"lib/{name}.rb"] = f'module {name.capitalize()}\n  def self.hello; "hello"; end\nend\n'
        plan.gitignore = [".bundle/", "vendor/bundle/"]
        return plan

    if lang == "php":
        composer = json.dumps({
            "name": f"example/{name}", "type": "project",
            "require": {"php": ">=8.1"},
            "autoload": {"psr-4": {"App\\": "src/"}},
        }, indent=2) + "\n"
        plan = InitPlan(files={"composer.json": composer})
        if template == "bin":
            plan.files["index.php"] = '<?php\necho "hello\\n";\n'
        plan.gitignore = ["vendor/"]
        return plan

    if lang == "cmake":
        cm = (f'cmake_minimum_required(VERSION 3.16)\n'
              f'project({name} C)\n\nset(CMAKE_C_STANDARD 11)\n')
        plan = InitPlan()
        if template == "bin":
            cm += f'\nadd_executable({name} src/main.c)\n'
            plan.files["src/main.c"] = '#include <stdio.h>\n\nint main(void) {\n    puts("hello");\n    return 0;\n}\n'
        elif template == "lib":
            cm += f'\nadd_library({name} src/lib.c)\n'
            plan.files["src/lib.c"] = "int lib_hello(void) { return 42; }\n"
        plan.files["CMakeLists.txt"] = cm
        plan.gitignore = ["build/"]
        return plan

    raise ValueError(f"不支持初始化语言: {lang}")


MANIFEST_FOR = {
    "rust": "Cargo.toml", "go": "go.mod", "node": "package.json",
    "python": "pyproject.toml", "dotnet": "",
    "java-maven": "pom.xml", "java-gradle": "build.gradle",
    "ruby": "Gemfile", "php": "composer.json", "cmake": "CMakeLists.txt",
}


def cmd_init(ns, root: Path) -> int:
    lang = ns.language
    if not lang:
        print(f"错误: 必须指定语言。可用: {', '.join(MANIFEST_FOR)}", file=sys.stderr)
        return 2
    if lang not in MANIFEST_FOR:
        print(f"错误: 不支持初始化语言: {lang}", file=sys.stderr)
        return 2

    manifest = MANIFEST_FOR[lang]
    existing = []
    if manifest and (root / manifest).exists():
        existing.append(manifest)
    if lang == "dotnet" and list(root.glob("*.csproj")):
        existing.append(next(root.glob("*.csproj")).name)
    if existing and not ns.force:
        print(f"错误: 已存在 {existing[0]}；如需重建请加 --force", file=sys.stderr)
        return 2

    raw_name = ns.name or root.name
    name = _sanitize_name(raw_name, lang)
    template = ns.template
    if template == "web" and lang != "node":
        print("错误: 模板 'web' 仅支持 node", file=sys.stderr)
        return 2

    try:
        plan = _plan_init(lang, root, name, template, ns.vcs)
    except ValueError as e:
        print(f"错误: {e}", file=sys.stderr)
        return 2

    if ns.dry_run:
        print(f"[dry-run] init {lang} · name={name} · template={template}")
        if plan.argv: print(f"  命令: {shlex.join(plan.argv)}")
        for path, content in plan.files.items():
            print(f"  文件: {path} ({len(content)} bytes)")
        for g in plan.gitignore: print(f"  .gitignore: {g}")
        return 0

    if plan.argv:
        print(f"→ {shlex.join(plan.argv)}", file=sys.stderr)
        r = subprocess.call(plan.argv, cwd=root)
        if r != 0:
            print(f"错误: 初始化命令失败 (exit {r})", file=sys.stderr)
            return r

    for rel, content in plan.files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        if p.exists() and not ns.force:
            print(f"警告: 跳过已存在文件 {rel}", file=sys.stderr)
            continue
        p.write_text(content, encoding="utf-8")
        print(f"  ✓ {rel}")

    if plan.gitignore:
        gi = root / ".gitignore"
        existing_lines = set(gi.read_text().splitlines()) if gi.exists() else set()
        add = [g for g in plan.gitignore if g not in existing_lines]
        if add:
            with gi.open("a") as f:
                if existing_lines and not gi.read_text().endswith("\n"):
                    f.write("\n")
                f.write("\n".join(add) + "\n")
            print(f"  ✓ .gitignore (+{len(add)})")

    if ns.vcs == "git" and not (root / ".git").exists():
        subprocess.call(["git", "init", "-q"], cwd=root)
        print("  ✓ git init")

    print(f"\n✓ 已在 {root} 初始化 {lang} 项目 '{name}' ({template})")
    if plan.post_hint: print(f"下一步: {plan.post_hint}")
    return 0


# ==========================================================================
# x 透传
# ==========================================================================

NATIVE_PM = {
    "rust":        "cargo",
    "go":          "go",
    "node":        _node_pm,
    "python":      lambda d: _py_pm(d)[0],
    "java-maven":  "mvn",
    "java-gradle": _gradle,
    "dotnet":      "dotnet",
    "ruby":        "bundle",
    "php":         "composer",
    "cmake":       "cmake",
    "make":        "make",
}


def cmd_x(ns, root: Path, workspaces: list[Workspace]) -> int:
    if not ns.x_args:
        print("用法: multi x <lang> <command> [args...]", file=sys.stderr)
        return 2
    lang, *native = ns.x_args
    ws = next((w for w in workspaces if w.adapter.name == lang), None)
    if not ws:
        print(f"错误: 未找到语言 '{lang}'", file=sys.stderr)
        return 2
    pm = NATIVE_PM.get(lang)
    if pm is None:
        print(f"错误: {lang} 无原生 CLI", file=sys.stderr)
        return 2
    if callable(pm):
        pm = pm(ws.path)
    argv = [pm] + native
    print(f"→ {shlex.join(argv)}", file=sys.stderr)
    if ns.dry_run: return 0
    try:
        return subprocess.call(argv, cwd=ws.path)
    except FileNotFoundError as e:
        print(f"错误: 找不到 {e.filename}", file=sys.stderr)
        return 127


# ==========================================================================
# 调度器
# ==========================================================================

def _assemble_argv(cmd: Cmd, trans: Trans, extra: list[str]) -> Union[list[str], str]:
    if cmd.shell:
        base = cmd.argv if isinstance(cmd.argv, str) else shlex.join(cmd.argv)
        parts = [base] + trans.tool + trans.script + extra
        return " ".join(p for p in parts if p)
    return list(cmd.argv) + trans.tool + list(cmd.passthrough) + trans.script + list(extra)


def _execute_one(ws: Workspace, action: str, spec: ActionSpec,
                 args: list[str], opts: dict, extra: list[str],
                 out_cfg: OutCfg, dry_run: bool,
                 env_overrides: list[str]) -> list[tuple[int, Optional[str]]]:
    try:
        produced = spec.factory(ws.path, args, opts)
    except ValueError as e:
        return [(2, str(e))]
    except NotImplementedError as e:
        return [(2, str(e))]
    if produced is None:
        return [(2, spec.skip_reason or f"'{action}' 在此状态不可用")]

    cmds = produced if isinstance(produced, list) else [produced]
    results = []
    for cmd in cmds:
        trans = spec.translate(action, opts, cmd)
        argv = _assemble_argv(cmd, trans, extra)
        disp = argv if isinstance(argv, str) else shlex.join(argv)
        if not dry_run:
            print(f"{ws.label()} → {disp}", file=sys.stderr)
        else:
            print(f"{ws.label()} [dry-run] → {disp}", file=sys.stderr)
        if dry_run:
            results.append((0, None)); continue
        cwd = (ws.path / cmd.cwd) if cmd.cwd else ws.path
        code, err = _run_command(argv, cmd.shell, cwd, out_cfg, env_overrides)
        results.append((code, err))
        if code != 0:
            break
    return results


def _run_all(action: str, workspaces: list[Workspace], args: list[str],
             opts: dict, extra: list[str], out_cfg: OutCfg, dry_run: bool,
             parallel: bool, keep_going: bool, env_overrides: list[str]) -> list[tuple[Workspace, int, Optional[str]]]:
    results = []
    multi = len(workspaces) > 1

    def one(ws: Workspace):
        spec = ws.adapter.actions[action]
        prefix = f"[{ws.rel}] ".encode() if parallel and multi else b""
        local_cfg = OutCfg(mode=out_cfg.mode, color=out_cfg.color,
                           quiet=out_cfg.quiet, prefix=prefix)
        rs = _execute_one(ws, action, spec, args, opts, extra, local_cfg,
                          dry_run, env_overrides)
        final_code = 0
        final_err = None
        for code, err in rs:
            if code != 0:
                final_code = code
                final_err = err
                break
        return ws, final_code, final_err

    if parallel and multi:
        with ThreadPoolExecutor(max_workers=min(len(workspaces), 8)) as ex:
            futs = {ex.submit(one, ws): ws for ws in workspaces}
            try:
                for fut in as_completed(futs):
                    ws, code, err = fut.result()
                    results.append((ws, code, err))
                    if code != 0 and not keep_going:
                        for f in futs: f.cancel()
                        break
            except KeyboardInterrupt:
                _term_all(grace=3.0, reason="中断")
                raise
    else:
        for ws in workspaces:
            if multi and not dry_run:
                print(f"\n=== {ws.label()} {ws.adapter.name} ===", file=sys.stderr)
            ws_r, code, err = one(ws)
            results.append((ws_r, code, err))
            if code != 0 and not keep_going:
                break
    return results


# ==========================================================================
# Help
# ==========================================================================

def print_list() -> None:
    print("支持的语言/构建系统:")
    for a in ADAPTERS:
        acts = sorted(a.actions)
        print(f"  {a.name:<12} {', '.join(acts)}")


def print_info(root: Path, workspaces: list[Workspace]) -> None:
    print(f"目录      : {root}")
    if not workspaces:
        print("检测到    : (无)")
        return
    print(f"检测到 {len(workspaces)} 个 workspace:")
    for ws in workspaces:
        reason = ", ".join(ws.reasons) or "-"
        print(f"  {ws.label():<22} {ws.adapter.name:<12} score={ws.score:<4} [{reason}]")
    if len(workspaces) > 1:
        print()
        print("提示: 可分别用 --only <lang|path> 过滤，-P 并行执行")


def print_help() -> None:
    print(f"""multi {__version__} - 统一多语言构建/运行工具

用法:
  multi [全局选项] <动作> [动作选项] [-- 透传参数...]

动作 - 内循环:
  build    编译/打包            run        运行
  test     测试                clean      清理产物
  deps     安装依赖            fmt        格式化
  lint     静态检查            check      快速检查
  get      获取/添加依赖       init       初始化项目
  remove   移除依赖            search     搜索包

动作 - 扩展:
  doc           生成文档       bench      基准测试
  pack          打包           publish    发布
  outdated      检查过时       audit      安全审计
  tree          依赖树         freeze     锁定清单
  version       工具链版本     install-local  安装到本地

动作 - 透传:
  x <lang> ...  直接调用原生 CLI

信息:
  info     检测详情             list       语言列表

全局选项:
  -C, --dir DIR        切换工作目录 (默认: .)
  -n, --dry-run        只打印命令，不执行
  -P, --parallel       并行执行所有 workspace
  -K, --keep-going     某 workspace 失败后继续
  -v, --verbose        详细输出
  -q, --quiet          静默（工具输出仍保留）
  -h, --help           显示帮助
      --lang LANG      强制语言
      --only PATTERN   只对匹配的 workspace 执行（可重复）
      --list           列出支持的语言
      --upward         向上查找最近工程根
      --depth N        扫描深度 (默认: 3)
      --color WHEN     auto|always|never
      --output MODE    auto|passthrough|prefix
      --changed        只对 git 变更的 workspace 执行
      --staged         只对暂存区变更
      --unstaged       只对工作区变更
      --since REV      与指定 revision 比较（隐含 --changed）
      --files PATH...  显式变更文件列表
      --version        显示版本

动作选项 (按动作过滤):
  -r, --release        生产模式
  -v, --verbose        工具详细输出
  -q, --quiet          工具静默
  -j, --jobs N         内部并行度
  -k, --filter PAT     测试过滤
  -w, --watch          监听模式
  -p, --port PORT      端口
  -e, --env K=V        环境变量（可重复）
  -D, --dev            开发依赖
  -u, --update         更新依赖
  -g, --global         全局安装
      --coverage       覆盖率
      --fail-fast      首次失败即停
      --timeout SEC    超时
      --no-cache       跳过缓存
      --all-features   全部特性
      --profile NAME   构建 profile
      --target SPEC    交叉编译目标
      --check          只检查
      --fix            自动修复
      --exact          精确版本
      --tag NAME       发布标签
      --registry R     发布源
      --allow-dirty    允许未提交改动
      --no-verify      跳过校验
      -o, --out-dir DIR输出目录
      --flat           扁平输出
      -d, --depth N    深度
      --all            全部

示例:
  multi build                              自动检测并构建
  multi build -r -j 8                      release 构建
  multi test -k auth --coverage            测试并收集覆盖率
  multi run -p 8080 -- --hot               运行并透传参数
  multi build -P                           并行构建所有 workspace
  multi get serde@1.0.0                    添加 Rust 依赖
  multi get -D jest                        添加开发依赖
  multi init rust -t lib                   初始化 Rust 库
  multi x go generate ./...                透传原生命令
  multi --changed test                     只测试 git 变更的 workspace
  multi --staged lint                      检查暂存区变更
""")


# ==========================================================================
# CLI 构造
# ==========================================================================

def _build_global_parser(add_help: bool = True) -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(add_help=add_help, formatter_class=argparse.RawTextHelpFormatter)
    p.add_argument("-C", "--dir", default=".", metavar="DIR")
    p.add_argument("-n", "--dry-run", action="store_true")
    p.add_argument("-P", "--parallel", action="store_true")
    p.add_argument("-K", "--keep-going", action="store_true")
    p.add_argument("-v", "--verbose", action="store_true")
    p.add_argument("-q", "--quiet", action="store_true")
    p.add_argument("--only", action="append", default=[], metavar="PATTERN")
    p.add_argument("--lang", metavar="LANG")
    p.add_argument("--list", action="store_true", dest="list_")
    p.add_argument("--upward", action="store_true")
    p.add_argument("--depth", type=int, default=3, metavar="N")
    p.add_argument("--color", choices=["auto", "always", "never"], default="auto")
    p.add_argument("--output", choices=["auto", "passthrough", "prefix"], default="auto")
    p.add_argument("--changed", action="store_true")
    p.add_argument("--staged", action="store_true")
    p.add_argument("--unstaged", action="store_true")
    p.add_argument("--since", metavar="REV")
    p.add_argument("--files", nargs="+", metavar="PATH")
    p.add_argument("--script-verbose", action="store_true", help=argparse.SUPPRESS)
    p.add_argument("--version", action="version", version=f"multi {__version__}")
    return p


def _add_action_opts(sp: argparse.ArgumentParser, action: str) -> None:
    supported = ACTION_OPTS.get(action, set())
    for name in sorted(supported):
        o = UNIVERSAL_OPTS[name]
        kwargs: dict[str, Any] = {"dest": name}
        if o.takes_value:
            kwargs["metavar"] = o.metavar
            kwargs["action"] = "append" if name in ("env",) else "store"
        else:
            kwargs["action"] = "store_true"
        sp.add_argument(*o.flags, **kwargs)


def _build_top_parser():
    """顶层解析器：只识别全局选项，动作后由子 parser 处理。"""
    p = _build_global_parser()
    return p


def _build_action_parser(action: str) -> argparse.ArgumentParser:
    sp = argparse.ArgumentParser(prog=f"multi {action}", add_help=False)
    sp.add_argument("-n", "--dry-run", action="store_true")
    _add_action_opts(sp, action)
    return sp


# ==========================================================================
# Main
# ==========================================================================

def main(argv: Optional[list[str]] = None) -> int:
    if argv is None:
        argv = sys.argv[1:]

    # 手动分离 `--` 后的透传参数
    passthrough: list[str] = []
    if "--" in argv:
        idx = argv.index("--")
        argv, passthrough = argv[:idx], argv[idx + 1:]

    # 提取 action（第一个不以 - 开头的参数）
    action = None
    action_idx = -1
    for i, a in enumerate(argv):
        if not a.startswith("-"):
            action = a
            action_idx = i
            break

    if action is None:
        # 无动作：--help / --version / --list
        parser = _build_top_parser()
        try:
            ns = parser.parse_args(argv)
        except SystemExit as e:
            return int(e.code or 0)
        if getattr(ns, "list_", False):
            print_list(); return 0
        print_help()
        return 0 if ns.verbose or ns.quiet else 1

    # 全局参数（动作前后）
    before = argv[:action_idx]
    after = argv[action_idx + 1:]

    top = _build_top_parser()
    try:
        ns, rest_before = top.parse_known_args(before)
    except SystemExit as e:
        return int(e.code or 0)

    # 把 rest_before（未知的全局前参数）与 after 合并进行二次解析
    # 简化：任何位置都可以给全局或动作选项，这里手动收集
    if action in ("info", "list", "x", "init"):
        # 特殊动作走专用路径
        if action == "list":
            print_list(); return 0
        if action == "info":
            root = Path(ns.dir).resolve()
            if not root.is_dir():
                print(f"错误: 目录不存在: {root}", file=sys.stderr); return 2
            workspaces = _resolve_workspaces(ns, root)
            print_info(root, workspaces); return 0
        if action == "x":
            root = Path(ns.dir).resolve()
            workspaces = _resolve_workspaces(ns, root)
            ns.x_args = after + ([n for n in rest_before if not n.startswith("-")] if rest_before else [])
            # 简化：x 的位置参数直接在 after 中
            ns.x_args = after
            return cmd_x(ns, root, workspaces)
        if action == "init":
            # 解析 init 专用选项
            root = Path(ns.dir).resolve()
            if not root.is_dir():
                print(f"错误: 目录不存在: {root}", file=sys.stderr); return 2
            i_parser = argparse.ArgumentParser(prog="multi init", add_help=False)
            i_parser.add_argument("language", nargs="?")
            i_parser.add_argument("-t", "--template", default="bin",
                                  choices=["bin", "lib", "web", "empty"])
            i_parser.add_argument("-y", "--yes", action="store_true")
            i_parser.add_argument("--name")
            i_parser.add_argument("-f", "--force", action="store_true")
            i_parser.add_argument("--vcs", choices=["none", "git"], default="none")
            i_parser.add_argument("-n", "--dry-run", action="store_true")
            try:
                ns_i, _ = i_parser.parse_known_args(after + ([n for n in rest_before if not n.startswith("-")] if rest_before else []))
            except SystemExit as e:
                return int(e.code or 0)
            ns_i.dry_run = ns_i.dry_run or ns.dry_run
            return cmd_init(ns_i, root)

    if action not in ACTION_OPTS and action not in ("get", "remove", "search", "version",
                                                     "install-local", "check", "doc",
                                                     "bench", "pack", "publish",
                                                     "outdated", "audit", "tree",
                                                     "freeze"):
        # 未知动作
        if action in ("build", "run", "test", "clean", "deps", "fmt", "lint"):
            pass  # 后面统一处理
        else:
            print(f"错误: 未知动作 '{action}'", file=sys.stderr)
            return 2

    root = Path(ns.dir).resolve()
    if not root.is_dir():
        print(f"错误: 目录不存在: {root}", file=sys.stderr); return 2

    # 向上查找
    det_root = root
    if ns.upward:
        cur = root
        for _ in range(7):
            found = discover_workspaces(cur, ns.depth)
            if found:
                det_root = cur; break
            if cur.parent == cur: break
            cur = cur.parent

    workspaces = discover_workspaces(det_root, ns.depth)

    if ns.lang:
        workspaces = [w for w in workspaces if w.adapter.name == ns.lang]
        if not workspaces:
            adapter = next((a for a in ADAPTERS if a.name == ns.lang), None)
            if not adapter:
                print(f"错误: 不支持的语言: {ns.lang}", file=sys.stderr); return 2
            workspaces = [Workspace(det_root, adapter, 999, ["--lang"], ".")]

    if ns.only:
        workspaces = [w for w in workspaces if _matches_only(w, ns.only)]

    # git 过滤
    git_filter_active = bool(ns.changed or ns.staged or ns.unstaged or ns.since or ns.files)
    if git_filter_active:
        if ns.files:
            changed = [Path(f).resolve() for f in ns.files]
        else:
            if not git_repo_root(det_root):
                print("错误: --changed 需要 git 仓库", file=sys.stderr); return 2
            changed = git_changed(det_root, since=ns.since,
                                  staged=ns.staged, unstaged=ns.unstaged)
            if changed is None:
                print("错误: 无法获取 git 变更", file=sys.stderr); return 2
        workspaces = filter_by_changed(workspaces, changed)
        if not workspaces:
            print(f"提示: {len(changed)} 个变更文件不涉及任何 workspace，跳过执行。",
                  file=sys.stderr)
            return 0

    if not workspaces:
        print("错误: 未检测到受支持的语言/workspace", file=sys.stderr); return 2

    if ns.script_verbose:
        print(f"workspaces: {[(w.rel, w.adapter.name) for w in workspaces]}", file=sys.stderr)

    # 解析动作选项
    sub = _build_action_parser(action)
    combined = after + ([n for n in rest_before if n.startswith("-")] if rest_before else [])
    try:
        ns_sub = sub.parse_args(combined)
    except SystemExit as e:
        return int(e.code or 0)

    opts = {k: v for k, v in vars(ns_sub).items()
            if k not in ("dry_run", "env") and v not in (None, False, [])}
    env_overrides = vars(ns_sub).get("env") or []
    dry_run = ns.dry_run or vars(ns_sub).get("dry_run", False)

    # 位置参数（在 after 中不以 - 开头的）
    if action in ("get", "remove", "search"):
        positional = [a for a in after if not a.startswith("-")]
    else:
        positional = []

    # 只保留支持此动作的 workspace
    supported = []
    for ws in workspaces:
        if action not in ws.adapter.actions:
            print(f"跳过 {ws.label()} {ws.adapter.name}: 不支持 '{action}'",
                  file=sys.stderr)
            continue
        supported.append(ws)

    if not supported:
        print(f"错误: 没有 workspace 支持 '{action}'", file=sys.stderr); return 2

    # 输出配置
    mode = _decide_mode(ns.output, len(supported))
    out_cfg = OutCfg(mode=mode, color=ns.color, quiet=ns.quiet)

    # 执行
    try:
        results = _run_all(action, supported, positional, opts, passthrough,
                           out_cfg, dry_run, ns.parallel, ns.keep_going, env_overrides)
    except KeyboardInterrupt:
        return 130

    # 汇总
    failed = [r for r in results if r[1] != 0]
    if len(supported) > 1 or failed:
        ok = sum(1 for r in results if r[1] == 0)
        print(f"\n汇总: {ok}/{len(results)} 成功", file=sys.stderr)
        for ws, code, err in failed:
            msg = err or f"退出码 {code}"
            print(f"  失败: {ws.label()} {ws.adapter.name} - {msg}", file=sys.stderr)

    return 0 if not failed else failed[0][1]


def _resolve_workspaces(ns, root: Path) -> list[Workspace]:
    det_root = root
    if getattr(ns, "upward", False):
        cur = root
        for _ in range(7):
            found = discover_workspaces(cur, getattr(ns, "depth", 3))
            if found:
                det_root = cur; break
            if cur.parent == cur: break
            cur = cur.parent
    workspaces = discover_workspaces(det_root, getattr(ns, "depth", 3))
    if getattr(ns, "lang", None):
        workspaces = [w for w in workspaces if w.adapter.name == ns.lang]
    if getattr(ns, "only", None):
        workspaces = [w for w in workspaces if _matches_only(w, ns.only)]
    return workspaces


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)

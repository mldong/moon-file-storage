#!/usr/bin/env bash
# 把每个 README 的「最小用法」代码块逐字抽出来，灌进一个独立工程，真编译真跑。
#
# 判的是"文档写的形状就是用户抄了能跑的东西"。2026-11-11 起这条门禁**不再自带别名表**：
# 上一版在 python 里备了一份 alias→包 的映射，于是 README 里那份 import 与那份 `moon add`
# 清单从来没被验过——包面冷启动就是这么抓出"只 add 自己那一件"的清单在新工程里跑不通。
# 现在原件就是判据，五处判死：
#   1. 「最小用法」里没有 import 块；
#   2. 代码里用了这份 README 自己没声明的别名（按单份判，不按全仓并集——用户只抄一份）；
#   3. 用了 async（`async test`／`await`）却没声明 `"moonbitlang/async"`；
#   4. import 里某一包所属的模块，没出现在同一份 README 的 `moon add` 清单上；
#   5. import 里某个模块在本仓任何 `moon.mod` 都读不到 pin（门禁不知道该钉哪一代），
#      或同一个别名在两份 README 里指两个包（灌进同一个工程就是编译错误）。
# 抽出来的块仍按原样真编译真跑，通过＝零警告 + failed: 0；警告不许豁免。
#
# 本仓各模块走 source 一档（临时 workspace 的 members 由"含 README.md＋moon.mod 的目录"现读，
# 与 CI 的 publish／消费腿两份清单由 scripts/module-manifest-check.sh 一起对照）；各家 SDK 走
# 注册表一档——pin 从消费它们的模块现读，装的是用户今天真装得到的那份（含 `mldong/moon-obs`，
# 2026-10-21 起在注册表）。EXTRA_MEMBERS 仍可用：SDK 改动还没发版、要先验 README 时把邻居仓
# 挂进工作区。
#
#   bash scripts/readme-check.sh              # 真编译真跑（要 MOON_HOME）
#   bash scripts/readme-check.sh --lint-only  # 只跑上面五条文档判据，不要工具链
#   bash scripts/readme-check.sh --selftest   # 五条各注入一个坏样本，逐条证明它敢红
set -euo pipefail
# 判据文案与 --selftest 的匹配串都是 UTF-8；Windows 控制台默认 GBK，python 写进管道的那一份
# 会被按 GBK 编码，grep 拿 UTF-8 模式去匹配就恒不中——红是红了，报的却是"没报这一条"。
export PYTHONIOENCODING=${PYTHONIOENCODING:-utf-8}
cd "$(dirname "$0")/.."
REPO=$(pwd -W 2>/dev/null || pwd)
MODE=${1:-run}
LINT="${TMPDIR:-/tmp}/moonfs-readme-lint.$$.py"
WORK=""
if [ "$MODE" = "run" ]; then
  : "${MOON_HOME:?真编译这一档需要先 export MOON_HOME（--lint-only 与 --selftest 不要工具链）}"
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/moonfs-readme-check.XXXXXX")
  trap 'rm -rf "$WORK" "$LINT"' EXIT
else
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/moonfs-readme-lint.XXXXXX")
  trap 'rm -rf "$WORK" "$LINT"' EXIT
fi

# 判定逻辑只有一份：写进临时文件，三条腿都调它。
cat > "$LINT" <<'PY'
import io, os, re, sys

repo, work = sys.argv[1], sys.argv[2]
do_write = "--write" in sys.argv[3:]
MUTATE = os.environ.get("README_LINT_MUTATE", "")
MUTATE_TARGET = "platform-cos/README.md"
SKIP_DIR = ("_build", ".mooncakes", ".git", "node_modules")
problems = []


def die(title):
    if problems:
        sys.stdout.write("%s\n  - %s\n" % (title, "\n  - ".join(problems)))
    raise SystemExit(1)


def read(path):
    text = io.open(path, encoding="utf-8").read()
    if MUTATE and path.replace("\\", "/").endswith(MUTATE_TARGET):
        text = mutate(text)
    return text


def mutate(text):
    """--selftest 的坏样本：只在内存里改一份 README，磁盘那份一个字都不动。"""
    if MUTATE == "no-import":
        return re.sub(r"```moonbit\nimport \{.*?\n\}\n```\n\n", "", text, count=1, flags=re.S)
    if MUTATE == "unknown-alias":
        return text.replace("@model.FileInfo", "@modl.FileInfo", 1)
    if MUTATE == "missing-add":
        return text.replace("moon add mldong/moon-hutool\n", "", 1)
    if MUTATE == "no-pin":
        return text.replace('"mldong/moon-hutool/http" @transport,', '"someone/else/http" @transport,', 1)
    if MUTATE == "alias-clash":
        return text.replace('"mldong/moon-hutool/http" @transport,', '"mldong/moon-hutool/http" @model,', 1)
    die("README CHECK FAIL: 不认识的注入名 %s" % MUTATE)


# ---- 模块与 pin：一律从 moon.mod 现读，脚本里不抄清单 ----
own = {}       # 本仓模块名 -> (目录, 版本)
ext = {}       # 外部模块 -> 版本（从消费它的那份 moon.mod 现读）
member_dirs = []
for dirpath, dirnames, filenames in os.walk(repo):
    dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIR)
    if "moon.mod" not in filenames:
        continue
    src = read(os.path.join(dirpath, "moon.mod"))
    name = re.search(r'^name\s*=\s*"([^"]+)"', src, re.M)
    ver = re.search(r'^version\s*=\s*"([^"]+)"', src, re.M)
    if not name or not ver:
        problems.append("%s：name/version 读不出来" % dirpath)
        continue
    own[name.group(1)] = (dirpath, ver.group(1))
    if os.path.exists(os.path.join(dirpath, "README.md")):
        member_dirs.append(dirpath)
    for m, v in re.findall(r'"([\w.-]+/[\w.-]+)@([\w.+-]+)"', src):
        if m in own:
            continue  # 兄弟模块由 workspace member 兑现，代次取它自己的那一行
        if m in ext and ext[m] != v:
            problems.append("%s：`%s` 在两处 moon.mod 里钉了两代（%s／%s），先对齐" % (dirpath, m, ext[m], v))
        ext.setdefault(m, v)

extra_names = set()
for p in [x for x in os.environ.get("EXTRA_MEMBERS", "").split() if x]:
    src = read(os.path.join(p, "moon.mod"))
    n = re.search(r'^name\s*=\s*"([^"]+)"', src, re.M)
    v = re.search(r'^version\s*=\s*"([^"]+)"', src, re.M)
    own[n.group(1)] = (p, v.group(1))
    extra_names.add(n.group(1))
    member_dirs.append(p)
member_dirs.sort(key=lambda p: p.replace("\\", "/"))
if not member_dirs:
    problems.append("%s：一个「含 README.md＋moon.mod 的模块目录」都没找到，这条门禁等于没跑" % repo)


def section(src, title):
    m = re.search(r"^##[ \t]+" + title + r"[ \t]*\n(.*?)(?=^##[ \t]|\Z)", src, re.M | re.S)
    return m.group(1) if m else None


def parse_imports(block):
    out = []
    for m in re.finditer(r'"([^"]+)"(?:[ \t]*@([A-Za-z_][A-Za-z0-9_]*))?', block):
        pkg = m.group(1)
        out.append((pkg, m.group(2) or pkg.rsplit("/", 1)[-1]))
    return out


def module_of(pkg):
    parts = pkg.split("/")
    return "/".join(parts[:2]) if len(parts) >= 2 else pkg


union = []          # (pkg, alias)，按首次出现保序
alias_owner = {}    # alias -> pkg（跨 README 查重）
docs = []
for d in [repo] + member_dirs:
    rel = os.path.relpath(d, repo).replace("\\", "/")
    slug = "root" if rel == "." else re.sub(r"[^a-z0-9]+", "_", rel.lower())
    src = read(os.path.join(d, "README.md"))
    body = section(src, "最小用法")
    if body is None:
        problems.append("%s：没有「## 最小用法」一节" % rel)
        continue
    found = re.findall(r"```moonbit[ \t]*\n(.*?)\n```", body, re.S)
    declared = {}
    decl = [b for b in found if b.lstrip().startswith("import {")]
    code = [b for b in found if not b.lstrip().startswith("import {")]
    if not code:
        problems.append("%s：「最小用法」里没有可编译的代码块" % rel)
        continue
    joined = "\n\n".join(code)
    if not decl:
        problems.append("%s：「最小用法」里没有 import 块（用户抄了这段不知道该引哪些包）" % rel)
    for pkg, alias in parse_imports("\n".join(decl)):
        declared[alias] = pkg
        if (pkg, alias) not in union:
            union.append((pkg, alias))
        prev = alias_owner.setdefault(alias, pkg)
        if prev != pkg:
            problems.append("%s：别名 @%s 在两处 import 块里指两个包（%s／%s）" % (rel, alias, prev, pkg))
    if "async test" not in joined and 'test "' not in joined:
        problems.append("%s：「最小用法」的代码块里没有 test" % rel)
    used = set(re.findall(r"@([A-Za-z_][A-Za-z0-9_]*)\.", joined))
    unknown = sorted(used - set(declared))
    if unknown:
        problems.append("%s：代码里用了这份 README 没声明的别名：%s" % (rel, " ".join("@" + u for u in unknown)))
    if (("async test" in joined) or ("await " in joined) or ("@async." in joined)) \
            and "moonbitlang/async" not in set(declared.values()):
        problems.append("%s：用了 async 却没声明 \"moonbitlang/async\"" % rel)
    adds = set(re.findall(r"^[ \t]*moon add ([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)",
                          section(src, "装法") or "", re.M))
    for pkg in sorted(set(declared.values())):
        mod = module_of(pkg)
        if mod == "moonbitlang/core":
            continue  # 标准库随工具链在场，不是一条 moon add
        if mod not in own and mod not in ext:
            problems.append("%s：import 里的 %s 读不到 pin（本仓没有任何 moon.mod 钉它），不知道往临时工程写哪一代" % (rel, pkg))
        elif mod not in adds:
            problems.append("%s：import 用到 %s，可「装法」里没有 `moon add %s`" % (rel, pkg, mod))
    docs.append((slug, joined))

if problems:
    die("README CHECK FAIL: 文档的 import／安装面不自洽")
if not docs:
    die("README CHECK FAIL: 一个 README 代码块都没抽到，这条门禁等于没跑")
if not do_write:
    print("README LINT PASS（%d 份文档块、%d 条 import，未注入 mutation）" % (len(docs), len(union)))
    raise SystemExit(0)

check = os.path.join(work, "readme_check")
os.makedirs(check, exist_ok=True)
for slug, joined in docs:
    io.open(os.path.join(check, "readme_%s_test.mbt" % slug), "w",
            encoding="utf-8", newline="\n").write(joined + "\n")

entries, deps = [], []
for pkg, alias in union:
    entries.append('  "%s",' % pkg if alias == pkg.rsplit("/", 1)[-1] else '  "%s" @%s,' % (pkg, alias))
    mod = module_of(pkg)
    if mod == "moonbitlang/core" or mod in extra_names:
        continue  # 标准库随工具链在场；EXTRA_MEMBERS 那份由工作区成员兑现，写了就是两条依赖
    line = '  "%s@%s",' % (mod, own[mod][1] if mod in own else ext[mod])
    if line not in deps:
        deps.append(line)
Q = chr(34)
io.open(os.path.join(check, "moon.pkg"), "w", encoding="utf-8", newline="\n").write(
    "import {\n" + "\n".join(entries) + "\n} for " + Q + "test" + Q +
    "\n\nsupported_targets = " + Q + "wasm+native" + Q + "\n")
io.open(os.path.join(check, "moon.mod"), "w", encoding="utf-8", newline="\n").write(
    "name = " + Q + "mldong/readme_check" + Q + "\nversion = " + Q + "0.0.0" + Q +
    "\npreferred_target = " + Q + "wasm" + Q + "\nimport {\n" + "\n".join(deps) + "\n}\n")
with io.open(os.path.join(work, "moon.work"), "w", encoding="utf-8", newline="\n") as fh:
    fh.write("members = [\n")
    for d in member_dirs:
        fh.write('  "%s",\n' % d.replace("\\", "/"))
    fh.write('  "./readme_check",\n]\n')
print("extracted %d block(s), imports %d, moon.mod deps %d, members %d"
      % (len(docs), len(entries), len(deps), len(member_dirs)))
PY

case "$MODE" in
  --lint-only)
    python "$LINT" "$REPO" "$WORK"
    ;;
  --selftest)
    ok=1
    if out=$(python "$LINT" "$REPO" "$WORK" 2>&1); then
      echo "  [绿样本] 通过：$out"
    else
      echo "  [绿样本] FAIL：原样文档应当过判据却红了" >&2
      printf '%s\n' "$out" >&2
      ok=0
    fi
    want() {
      case "$1" in
        no-import) echo "没有 import 块" ;;
        unknown-alias) echo "没声明的别名" ;;
        missing-add) echo '里没有 `moon add' ;;
        no-pin) echo "读不到 pin" ;;
        alias-clash) echo "指两个包" ;;
      esac
    }
    for m in no-import unknown-alias missing-add no-pin alias-clash; do
      if out=$(README_LINT_MUTATE=$m python "$LINT" "$REPO" "$WORK" 2>&1); then
        echo "  [$m] FAIL：注入坏样本后仍然过关，这道判据是死的" >&2
        ok=0
      elif ! printf '%s' "$out" | grep -q "$(want "$m")"; then
        echo "  [$m] FAIL：红了，但报的不是这一条（期望「$(want "$m")」）" >&2
        printf '%s\n' "$out" >&2
        ok=0
      else
        echo "  [$m] 红得对：$(printf '%s\n' "$out" | grep -m1 "$(want "$m")" | sed 's/^ *— *//')"
      fi
    done
    [ "$ok" = "1" ] || { echo "SELFTEST FAIL: 有判据不敢红" >&2; exit 1; }
    echo "SELFTEST PASS: 五条文档判据逐个注入坏样本都敢红，且各报自己那一条"
    ;;
  run)
    CHECK="$WORK/readme_check"
    mkdir -p "$CHECK"
    python "$LINT" "$REPO" "$WORK" --write
    cd "$WORK"
    log=$(moon test --target wasm -j 1 ./readme_check 2>&1) || true
    printf '%s\n' "$log" | tail -5
    if [ "$(printf '%s\n' "$log" | bash "$REPO/scripts/own-warn.sh")" != "0" ]; then
      printf '%s\n' "$log" | grep -B2 -A 8 "Warning" | head -40
      echo "README CHECK FAIL: 抽出来的代码有本仓警告（零警告口径下这是错误）" >&2
      exit 1
    fi
    if printf '%s' "$log" | grep -q "failed: 0"; then
      echo "README CHECK PASS（零警告，真编译真跑）"
    else
      echo "README CHECK FAIL" >&2
      exit 1
    fi
    ;;
  *)
    echo "用法：bash scripts/readme-check.sh [--lint-only|--selftest]" >&2
    exit 2
    ;;
esac

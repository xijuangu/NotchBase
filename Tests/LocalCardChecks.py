"""用临时 Swift 模块检查个人版自动注册，不读取用户的 LocalModules。"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
script = root / "scripts/local_cards.py"
scratch = root / "build/native-tests"
scratch.mkdir(parents=True, exist_ok=True)


def generate(project, error=None):
    stage = project / "临时 构建"
    stage.mkdir()
    result = subprocess.run([sys.executable, script, stage], cwd=project, capture_output=True, text=True)
    if error:
        assert result.returncode and error in result.stderr and not list(stage.iterdir()), result
        return
    assert result.returncode == 0, result.stderr
    paths = (stage / "local-sources").read_bytes().split(b"\0")
    assert paths[-1] == b""
    return [Path(os.fsdecode(p)) for p in paths[:-1]]


def put(path, source=""):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(source)
    return path


with tempfile.TemporaryDirectory(dir=scratch) as temp:
    work = Path(temp)
    for mode in ("manual", "cards", "both"):
        project = work / mode
        modules = project / "LocalModules"
        expected = []
        if mode != "cards":
            put(modules / "Sources/LocalModules.swift", """
                enum LocalModules {
                    @MainActor static func register(in registry: ModuleRegistry) {
                        registry.register(Legacy())
                    }
                }""")
            put(modules / "Sources/Nested/Legacy.swift", 'struct Legacy: Card { let id = "old" }')
            expected.append("old")
        if mode != "manual":
            put(modules / "Cards/Second/文字 测试.swift", 'struct Second: Card { let id = "second" }')
            put(modules / "Cards/First/First.swift", 'struct First: Card { let id = value }')
            put(modules / "Cards/First/Helper.swift", 'let value = "first"')
            put(modules / "Cards/First/.DS_Store")
            expected.extend(["first", "second"])
        def snapshot():
            return {p: p.read_bytes() for p in modules.rglob("*") if p.is_file()}

        before = snapshot()
        sources = generate(project)
        assert snapshot() == before
        assert set(sources[1:]) == {f for f in before if f.suffix == ".swift"}
        app = put(project / "Host.swift", """
            protocol Card { var id: String { get } }
            @MainActor final class ModuleRegistry {
                var ids: [String] = []
                func register(_ card: any Card) { ids.append(card.id) }
            }
            @main struct Checks {
                @MainActor static func main() {
                    let registry = ModuleRegistry()
                    LocalCardCatalog.register(in: registry)
                    print(registry.ids.joined(separator: ","))
                }
            }""")
        binary = project / "check"
        env = dict(os.environ, HOME=str(work), CFFIXED_USER_HOME=str(work), TMPDIR=str(work),
                   CLANG_MODULE_CACHE_PATH=str(scratch / "cache"))
        subprocess.run(["swiftc", "-swift-version", "6", "-parse-as-library", app, *sources, "-o", binary],
                       cwd=project, env=env, check=True)
        assert subprocess.check_output([binary], cwd=project, env=env, text=True).strip() == ",".join(expected)

    for index, (name, issue) in enumerate([
        ("Cards/", "找不到个人模块"),
        ("Sources/Other.swift", "缺少 LocalModules"),
        ("Cards/Bad()/", "类型名"),
        ("Cards/3Card/", "类型名"),
        ("Cards/Self/", "类型名"),
        ("Cards/Alone.swift", "类型名"),
        ("Cards/Empty/", "缺少 .swift"),
        ("Cards/Test/Package.swift", "Package.swift"),
        ("Cards/Test/Setup.sh", "只接受一层"),
        ("Cards/Test/Sources/Test.swift", "只接受一层"),
        ("Cards/Test/LocalCardCatalog.swift", "文件名冲突"),
        ("Sources/Package.swift", "Package.swift"),
    ]):
        project = work / f"bad{index}"
        path = project / "LocalModules" / name
        if name.endswith("/"):
            path.mkdir(parents=True)
        else:
            put(path)
        generate(project, issue)

    project = work / "collision"
    for name in ("Foo", "Bar"):
        put(project / "LocalModules/Cards" / name / "Same.swift")
    generate(project, "文件名冲突")

    for index, suffix in enumerate(("", "Sources", "Cards", "Cards/First", "Cards/First/First.swift")):
        project = work / f"link{index}"
        path = project / "LocalModules" / suffix
        path.parent.mkdir(parents=True)
        path.symlink_to(work / "both/LocalModules" / suffix)
        generate(project, "符号链接")

print("Swift 模块安装通过 · 自动注册、手写兼容、混合顺序、文件名冲突、目录校验、拒绝符号链接与脚本")

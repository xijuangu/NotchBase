"""为 --local 收集可信的 Swift 源码，只在临时构建目录生成注册入口。"""
import os
from pathlib import Path
import re
import sys


def entries(folder):
    if folder.is_symlink() or (folder.exists() and not folder.is_dir()):
        raise ValueError(f"请为 {folder} 提供本机目录。若使用了符号链接，请换成原目录。")
    if not folder.exists():
        return
    for path in sorted(folder.iterdir()):
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise ValueError(f"请将 {path} 换成普通文件或目录。若使用了符号链接，请换成原件。")
        if path.name == ".DS_Store" and path.is_file():
            continue
        if re.fullmatch(r"Package(?:@swift-.*)?\.swift", path.name, re.IGNORECASE):
            raise ValueError(f"请移出 {path}，只保留模块的 Swift 源文件。")
        yield path


def manual_sources(folder):
    for path in entries(folder):
        if path.is_dir():
            yield from manual_sources(path)
        elif path.suffix == ".swift":
            yield path


def generate(stage):
    root = Path("LocalModules")
    if root.is_symlink() or (root.exists() and not root.is_dir()):
        raise ValueError("请使用本机的 LocalModules 目录。若使用了符号链接，请换成原目录。")

    # 保留旧式注册，不修改手写文件，也不自动拾取未注册的旧卡片。
    manual = root / "Sources"
    sources = list(manual_sources(manual))
    calls = []
    if sources:
        if manual / "LocalModules.swift" not in sources:
            raise ValueError("旧式源码缺少 LocalModules/Sources/LocalModules.swift，请补上入口或改用 Cards。")
        calls.append("LocalModules.register(in: registry)")

    for card in entries(root / "Cards"):
        if not card.is_dir() or not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", card.name) or card.name in {
            "Any", "Self", "Protocol", "Type", "LocalCardCatalog", "LocalModules"
        }:
            raise ValueError(f"{card} 应为以大写英文字母开头的 Swift 类型名目录，只可含英文字母、数字和下划线。")
        files = list(entries(card))
        if not files:
            raise ValueError(f"{card} 缺少 .swift 文件，请添加源文件或移走空目录。")
        for source in files:
            if not source.is_file() or source.suffix != ".swift" or source.name.startswith("."):
                raise ValueError(f"请移出 {source}，卡片目录只接受一层 .swift 文件。")
        sources.extend(files)
        calls.append(f"registry.register({card.name}())")

    if not calls:
        raise ValueError("找不到个人模块。请将源码放入 LocalModules/Cards/类型名/，详见 docs/INSTALL-MODULES.md。")

    # 所有文件属于同一 Swift 目标。提前说明重名位置，避免编译后才出现歧义。
    catalog = stage / "LocalCardCatalog.swift"
    seen = {p.name.casefold(): p for p in Path("Sources/NotchBase").rglob("*.swift")}
    for source in [catalog, *sources]:
        previous = seen.setdefault(source.name.casefold(), source)
        if previous != source:
            raise ValueError(f"{source} 与 {previous} 文件名冲突。请重命名个人模块的文件，保留类型名。")
    with catalog.open("x", encoding="utf-8") as file:
        file.write("@MainActor\nenum LocalCardCatalog {\n    static func register(in registry: ModuleRegistry) {\n")
        for call in calls:
            file.write(f"        {call}\n")
        file.write("    }\n}\n")
    with (stage / "local-sources").open("xb") as file:
        for path in [catalog, *sources]:
            file.write(os.fsencode(path.absolute()) + b"\0")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("请运行 ./scripts/build_app.sh --local。")
    try:
        generate(Path(sys.argv[1]))
    except (OSError, ValueError) as error:
        raise SystemExit(f"个人版构建未开始。{error}")

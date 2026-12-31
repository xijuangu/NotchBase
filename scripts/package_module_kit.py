#!/usr/bin/env python3
"""使用固定文件清单构建可独立使用的双平台 SDK。"""
import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import re
import sys
from zipfile import ZipFile, ZipInfo, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
SOURCES = {
    'README.md': 'SDK/README.md',
    'LICENSE': 'LICENSE',
    'VERSION': 'VERSION',
    'macOS/Tools/DropPayload.swift': 'Sources/NotchBase/Core/DropPayload.swift',
    'macOS/Tools/NoticeQueue.swift': 'Sources/NotchBase/Modules/NoticeQueue.swift',
    'macOS/Tools/NoticePresentation.swift': 'Sources/NotchBase/Core/NoticePresentation.swift',
    'macOS/Tools/CompactNoticeView.swift': 'Sources/NotchBase/UI/CompactNoticeView.swift',
    **{f'Data/{name}.json': f'Examples/LocalStatus/{name}.json' for name in ('Build', 'Quota', 'Services')},
    **{f'skills/notchbase-module-dev/{name}': f'SDK/skills/notchbase-module-dev/{name}'
       for name in ('SKILL.md', 'agents/openai.yaml', 'references/authoring.md',
                    'references/notices.md', 'references/layout.md',
                    'references/capabilities.md', 'references/patterns.md')},
    **{f'macOS/{name}': f'SDK/{name}' for name in (
        'Examples/Counter.swift', 'build_plugin.sh', 'Package.swift',
        'module.py', 'Tools/Preview.swift', 'Examples/Hydration.swift',
        'Examples/FocusLab/Module.swift', 'Examples/FocusLab/module.json',
        'Examples/DropCount/Module.swift', 'Examples/DropCount/module.json',
        'Examples/LocalStatus/Module.swift', 'Examples/LocalStatus/module.json',
        'Examples/Transfer/Module.swift', 'Examples/Transfer/module.json',
        'Sources/NotchBaseSDK/CompactNotice.swift', 'Sources/NotchBaseSDK/ModuleLayout.swift',
        'Examples/Pages/Module.swift', 'Examples/Pages/ListCard.swift', 'Examples/Pages/module.json',
        'Examples/Draft/Module.swift', 'Examples/Draft/module.json',
        'Sources/NotchBaseSDK/ModuleUI.swift', 'Sources/NotchBaseSDK/ModuleControls.swift',
        'Sources/NotchBaseSDK/ModuleMotion.swift', 'Sources/NotchBaseSDK/ModuleLifecycle.swift',
        'Sources/NotchBaseSDK/FileDragHandle.swift', 'Sources/NotchBaseSDK/ShelfSnapshot.swift',
        'Sources/NotchBaseSDK/ModuleAPI.swift', 'Sources/NotchBaseSDK/SettingsStore.swift',
    )},
    **{f'Windows/{name}': f'windows/{name}' for name in (
        'Build-Plugin.ps1', 'Directory.Build.props', 'Examples/Counter/Counter.cs',
        'Module.ps1', 'Tools/Preview.cs', 'NotchBase/Platform/ModuleDrop.cs', 'SDK/ModuleUI.cs',
        'Examples/DropCount/Module.cs', 'Examples/DropCount/module.json',
        'Examples/Quota/Module.cs', 'Examples/Quota/module.json',
        'Examples/Hydration/Hydration.cs', 'Examples/Hydration/module.json',
        'Examples/FocusLab/Module.cs', 'Examples/FocusLab/module.json',
        'Examples/LocalStatus/Module.cs', 'Examples/LocalStatus/module.json',
        'Examples/Transfer/Module.cs', 'Examples/Transfer/module.json',
        'Examples/Session/Module.cs', 'Examples/Session/module.json',
        'Examples/Pages/Module.cs', 'Examples/Pages/Checklist.cs', 'Examples/Pages/module.json',
        'SDK/ModuleActivity.cs', 'SDK/ModuleCardUI.cs', 'SDK/ModuleSettingsUI.cs', 'SDK/ModuleTheme.xaml',
        'SDK/CompactNotice.cs', 'SDK/CompactIndicator.cs', 'SDK/ModuleLayout.cs',
        'NotchBase/Extensions/ModuleDraft.cs', 'NotchBase/Extensions/IndicatorState.cs', 'NotchBase/Panel/IndicatorLine.cs',
        'Core/PageMeasurement.cs', 'Core/NoticeReading.cs', 'NotchBase/Panel/NoticeQueue.cs', 'NotchBase/Panel/NoticeLine.cs',
        'NotchBase/Panel/NoticeUI.cs', 'NotchBase/app.manifest',
        'SDK/Module.cs', 'SDK/NotchBase.SDK.csproj', 'SDK/Pack/Program.cs',
        'Core/CardFile.cs', 'Core/DropText.cs', 'Core/LocalPaths.cs', 'Core/PluginFile.cs', 'Core/PluginMetadata.cs',
    )},
}


def package(root: Path, name: str) -> bytes:
    output = BytesIO()
    with ZipFile(output, 'w', compression=ZIP_STORED) as archive:
        for target, source in sorted(SOURCES.items()):
            path = root / source
            if path.resolve() != path or not path.is_file():
                raise ValueError(f'请检查开发包输入 {source}')
            content = path.read_bytes().replace(b'\r\n', b'\n')
            content.decode('utf-8')
            if target == 'README.md':
                version = (root / 'VERSION').read_text().strip()
                for path in ('blob', 'tree'):
                    content = content.replace(f'/{path}/main/'.encode(), f'/{path}/v{version}/'.encode())
            item = ZipInfo(f'{name}/{target}', (2026, 1, 1, 0, 0, 0))
            item.create_system = 3
            item.external_attr = (0o100755 if target.endswith('.sh') else 0o100644) << 16
            archive.writestr(item, content)
    data = output.getvalue()
    with ZipFile(BytesIO(data)) as check:
        if check.testzip() or len(check.infolist()) != len(SOURCES):
            raise ValueError('开发包校验失败')
    return data


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--revision', type=int, help='同一版本的文档修订号，从 2 开始。省略时生成常规开发包。')
    cli.add_argument('--check', action='store_true', help='将验证用的开发包写到 build/checks')
    args = cli.parse_args()
    version = (ROOT / 'VERSION').read_text(encoding='utf-8').strip()
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
        raise ValueError('请确认 VERSION')
    name = f'NotchBase-v{version}-ModuleKit'
    if args.revision is not None:
        if args.revision < 2:
            cli.error('修订号从 2 开始')
        name += f'-r{args.revision}'
    data = package(ROOT, name)
    out = ROOT / 'build' / ('checks' if args.check else 'release')
    out.mkdir(exist_ok=True, parents=True)
    target = out / f'{name}.zip'
    sidecar = target.with_suffix('.zip.sha256')
    if out.resolve() != out or target.is_symlink() or sidecar.is_symlink():
        raise ValueError('请检查开发包输出目录')
    target.write_bytes(data)
    checksum = f'{hashlib.sha256(data).hexdigest()}  {target.name}\n'
    sidecar.write_bytes(checksum.encode('ascii'))
    print(f'开发包 · {len(SOURCES)} 份文件 · {len(data)} 字节')
    print(checksum, end='')


if __name__ == '__main__':
    main()

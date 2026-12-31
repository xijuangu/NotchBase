"""Check in-repository documentation and the public download targets offline."""
import json
import pathlib
import os
import re
import sys
from urllib.parse import unquote

sys.stdout.reconfigure(encoding='utf-8')
sys.stderr.reconfigure(encoding='utf-8')

root = pathlib.Path(__file__).resolve().parents[1]
version = (root / 'VERSION').read_text(encoding='utf-8').strip()
# Development builds may need a new SDK version before public downloads exist.
# As soon as the release heading replaces 开发中, require the complete release set.
changelog = (root / 'CHANGELOG.md').read_text(encoding='utf-8')
published = version
if f'## [{version}] · 开发中' in changelog.splitlines():
    if os.environ.get("GITHUB_REF", "").startswith("refs/tags/v"):
        raise SystemExit('发布标签需要正式的更新记录与下载链接')
    release = re.search(r'^## \[([\d.]+)\]\(https://github\.com/xijuangu/NotchBase/releases/tag/v\1\)', changelog, re.M)
    if not release:
        raise SystemExit('请在更新记录中保留当前公开版的发布链接')
    published = release[1]
prefix = 'https://github.com/xijuangu/NotchBase/releases/download/'
kit = 'ModuleKit-r2.zip' if published in ('2.8.0', '2.10.1') else 'ModuleKit.zip'
downloads = {
    f'{prefix}v{published}/NotchBase-v{published}-{platform}{checksum}'
    for platform in ('macOS-arm64-adhoc.zip', 'Windows-x64-Setup.exe', kit)
    for checksum in ('', '.sha256')
}
if tuple(map(int, published.split('.'))) >= (2, 8, 0):
    quota = json.loads((root / 'windows/Modules/AIQuota/module.json').read_text(encoding='utf-8'))
    # The 2.8.0 release keeps the original standalone download while the module evolves.
    module_version = '1.0.0' if published == '2.8.0' else quota['version']
    downloads.update(f"{prefix}v{published}/NotchBase-AIQuota-v{module_version}-{platform}.notchplugin{checksum}"
                     for platform in ('macOS-arm64', 'Windows-x64') for checksum in ('', '.sha256'))
palette = root / 'Examples/Palette/README.md'
media = {prefix + 'media-tide/' + name for name in (
    'NotchBase-Tide-Palette.zip', 'Tide.png', 'Palette-SHA256SUMS.txt',
)}
sources = sorted([*root.glob('*.md'), *(root / 'docs').rglob('*.md'), root / 'SDK/README.md',
                  *(root / 'SDK/skills').rglob('*.md'), root / 'Tests/Compatibility/README.md', palette])
pages = {}
anchors = {}
errors = []
for path in sources:
    body = path.read_text(encoding='utf-8')
    pages[path] = re.sub(r'^(```|~~~).*?^\1', '', body, flags=re.M | re.S)
    headings = re.findall(r'^#{1,6} (.+)$', pages[path], re.M)
    anchors[path] = {re.sub(r'[^\w\- ]', '', h.lower()).replace(' ', '-') for h in headings}

found = set()
examples = set()
total = 0
for path, body in pages.items():
    for link in re.findall(r'\]\(([^)\s]+)\)', body) + re.findall(r'<img\s+[^>]*src="([^"]+)"', body):
        total += 1
        if link.startswith(('https://', 'http://')):
            if link.startswith(prefix) and path.name != 'CHANGELOG.md':
                if link in media:
                    if path == palette:
                        examples.add(link)
                    continue
                if link not in downloads:
                    errors.append(f'{path.name} 版本或包名与公开版 {published} 不匹配 {link}')
                if path == root / 'README.md':
                    found.add(link)
            continue
        local, _, anchor = unquote(link).partition('#')
        target = (path.parent / local).resolve() if local else path
        if not target.is_relative_to(root) or not target.exists():
            errors.append(f'{path.name} 缺失文件 {link}')
        elif target in anchors and anchor and anchor not in anchors[target]:
            errors.append(f'{path.name} 标题不存在 {link}')

for link in sorted(media - examples):
    errors.append(f'取色板示例缺少下载 {link}')
for link in sorted(downloads - found):
    errors.append(f'首页缺少下载 {link}')
if f'## [{version}]' not in pages[root / 'CHANGELOG.md']:
    errors.append(f'请补充 {version} 更新记录')
if errors:
    raise SystemExit('\n'.join(errors))
print(f'文档检查通过 · {len(pages)} 份说明，{total} 个引用，{len(downloads)} 个 v{published} 下载入口，{len(examples)} 个取色板附件')

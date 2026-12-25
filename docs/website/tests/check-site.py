"""Offline check of website references, screenshots, copy and mirrored captions."""
import base64
import json
import re
import shutil
import statistics
import subprocess
import sys
from html import unescape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
MANUAL = ROOT.parent / "FastCmd-用户手册.html"
MANUAL_HREF = "../" + MANUAL.name
BANNED = (
    "试跑", "赋能", "一站式", "随心", "沉淀", "闭环", "让每一次",
    "不止于", "开启你的", "极致体验", "全链路", "工作流跃迁",
    "只是开始", "别再", "桌面工具",
)
ROUTES = {f"/downloads/latest/{key}" for key in ("bundled", "clean", "portable")}


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.path = path
        self.ids = set()
        self.references = []
        self.films = set()
        self.demos = {}
        self.tabs = {}
        self.panels = {}
        self.chapters = []
        self.tablist = None
        self.feed(path.read_text(encoding="utf-8"))

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            assert attrs["id"] not in self.ids, (self.path, "Duplicate id", attrs["id"])
            self.ids.add(attrs["id"])
        if tag == "section" and "chapter" in attrs.get("class", "").split():
            self.chapters.append(attrs["id"])
        self.references.extend(attrs[key] for key in ("href", "src", "poster") if attrs.get(key))
        if tag == "meta" and attrs.get("http-equiv", "").lower() == "refresh":
            self.references.append(attrs["content"].split("url=", 1)[1])
        if "data-tour-trigger" in attrs:
            self.films.add(attrs["href"])
        if tag == "article" and "param-card" in attrs.get("class", "").split():
            demo = attrs["data-demo"]
            assert demo not in self.demos, (self.path, demo)
            self.demos[demo] = attrs["data-group"]
            self.panels[demo] = attrs
        if attrs.get("role") == "tablist":
            assert self.tablist is None
            self.tablist = attrs
        if tag == "button" and attrs.get("role") == "tab":
            name = attrs["data-type"]
            assert name not in self.tabs
            self.tabs[name] = attrs


pages = {path: Page(path) for path in ROOT.glob("*.html")}
assert {path.name for path in pages} == {"index.html", "parameters.html", "guide.html"}
home = (ROOT / "index.html").read_text(encoding="utf-8")
manual = Page(MANUAL)
manual_source = MANUAL.read_text(encoding="utf-8")


def copy_text(markup):
    return unescape(re.sub(r"<[^>]+>", "", markup)).strip()


def assert_copy(pattern, expected, source=home):
    match = re.search(pattern, source, re.S)
    assert match is not None, ("Missing copy element", pattern)
    actual = copy_text(match.group(1))
    assert actual == expected, ("Unexpected copy", actual, expected)


assert_copy(r"<title>(.*?)</title>", "FastCMD — Windows 命令工作台与脚本管理器")
assert_copy(r"<h1\b[^>]*>(.*?)</h1>", "存下常用命令，下次填表运行。")
assert_copy(
    r'<p\b[^>]*\bclass="hero-description"[^>]*>(.*?)</p>',
    "在终端右键保存命令。把常改的路径和文件名设为参数，FastCMD 会自动生成表单。",
)
for section, expected in {
    "problems": "还在记事本中拷贝粘贴脚本？",
    "download": "下载 FastCMD（本站直连）",
}.items():
    assert_copy(rf'<section\b[^>]*\bid="{section}"[^>]*>\s*.*?<h2\b[^>]*>(.*?)</h2>', expected)

assert {"start", "manual", "problems", "features", "guide", "download"} <= pages[ROOT / "index.html"].ids
index = re.search(r'<nav class="manual-columns".*?</nav>', home, re.S).group()
assert len(manual.chapters) == 15
chapter_titles = dict(re.findall(r'<h2 id="([^"]+)-title">(.*?)</h2>', manual_source, re.S))
index_links = re.findall(r'<a href="([^"]+)">(.*?)</a>', index, re.S)
assert len(index_links) == len(manual.chapters)
for number, (key, (href, label)) in enumerate(zip(manual.chapters, index_links), 1):
    assert href == MANUAL_HREF + "#" + key, (number, key, href)
    assert copy_text(label) == f"{number:02d}" + copy_text(chapter_titles[key]), (key, label)
assert f'href="{MANUAL_HREF}" download="{MANUAL.name}"' in home
for controls in ("preview-switch", "launcher-tabs", "step-tabs"):
    group = re.search(rf'<div class="[^"]*\b{controls}\b[^"]*".*?</div>', home, re.S).group()
    targets = re.findall(r'aria-controls="([^"]+)"', group)
    assert len(set(targets)) == group.count("<button") >= 2
    assert set(targets) <= pages[ROOT / "index.html"].ids
    assert group.count('aria-pressed="true"') == 1
assert not {"playground", "videos"} & pages[ROOT / "index.html"].ids
assert not re.search(r'#(?:playground|videos)\b', home)
assert "观看实录" in home and len(pages[ROOT / "index.html"].films) == 1
assert all(label in home for label in ("01 / THE WORKFLOW", "02 / FEATURES", "03 / GET STARTED"))

problems = re.search(r'<section\b[^>]*\bid="problems"[^>]*>(.*?)</section>', home, re.S)
assert problems is not None
assert [copy_text(heading) for heading in re.findall(r"<h3\b[^>]*>(.*?)</h3>", problems.group(1), re.S)] == [
    "翻历史记录找旧命令",
    "打开源码手动改路径和参数",
    "到处切窗口、进目录跑脚本",
    "把脚本发给同事前还得先删密钥",
]

checks = 0
referenced_assets = set()
headers, footers = set(), set()
for path, page in pages.items():
    html = path.read_text(encoding="utf-8")
    header = re.search(r'<header class="topbar">.*?</header>', html, re.S).group()
    assert f'href="{path.name}" aria-current="page"' in header
    assert header.count('aria-current="page"') == 1
    headers.add(header.replace(' aria-current="page"', ''))
    footer = re.search(r'<footer class="foot">.*?</footer>', html, re.S).group()
    footers.add(footer)
    for menu in (header, footer):
        assert f'href="{MANUAL_HREF}">用户手册</a>' in menu
    assert 'href="product.css"' in html and 'src="site.js"' in html
    for word in BANNED:
        assert word not in html, (path, word)
    # An SVG path command such as v12 is not a product version label.
    copy = copy_text(html).casefold()
    for word in ("PopTools", "V1", "迁移", "Decade", "ZIO"):
        assert word.casefold() not in copy, (path, word)
    for ref in page.references:
        url = urlsplit(ref)
        if url.scheme or url.netloc:
            assert url.scheme in ("https", "http", "mailto"), (path, ref)
        elif url.path in ROUTES:
            assert "download" in html, (path, ref)
        elif url.path == MANUAL_HREF:
            if url.fragment:
                assert unquote(url.fragment) in manual.ids, (path, ref)
        else:
            target = (path.parent / unquote(url.path)).resolve() if url.path else path
            assert target.is_relative_to(ROOT) and target.is_file(), (path, ref)
            if target.is_relative_to(ROOT / "assets"):
                referenced_assets.add(target.relative_to(ROOT / "assets").as_posix())
            if url.fragment and target in pages:
                assert unquote(url.fragment) in pages[target].ids, (path, ref)
        checks += 1
    for film in page.films:
        assert (ROOT / film).with_suffix(".zh.vtt").is_file(), (path, film)
        assert (ROOT / film.replace(".mp4", "-poster.jpg")).is_file(), (path, film)
        referenced_assets.add(Path(film).with_suffix(".zh.vtt").name)

assert len(headers) == len(footers) == 1, "Shared navigation/footer diverged"
assets = {path.relative_to(ROOT / "assets").as_posix() for path in (ROOT / "assets").rglob("*") if path.is_file()}
focus_sizes = {
    "terminal-run": (660, 330),
    "terminal-add-script": (600, 420),
    "editor-param": (744, 690),
    "form-default": (760, 280),
    "console-output": (680, 284),
}
screenshots = {f"screenshots/{name}.jpg": (1280, 720) for name in focus_sizes}
screenshots.update({f"screenshots/{name}-focus.jpg": size for name, size in focus_sizes.items()})
screenshots.update({
    "screenshots/share-clipboard-focus.jpg": (688, 240),
    "screenshots/import-script-focus.jpg": (710, 215),
})
previews = {
    "screenshots/script-form.webp": "fig-summary",
    "screenshots/script-panel.webp": "fig-palette",
    "screenshots/video-timeline.webp": "fig-review",
}
for name, figure in previews.items():
    source = re.search(rf'<figure id="{figure}".*?</figure>', manual_source, re.S).group()
    src = re.search(r'src="data:image/webp;base64,([^"]+)"', source).group(1)
    assert (ROOT / "assets" / name).read_bytes() == base64.b64decode(src, validate=True), (name, figure)
    dimensions = re.search(r'width="\d+" height="\d+"', source).group()
    assert f'<img src="assets/{name}" {dimensions}' in home
assert assets == set(screenshots) | set(previews) | {
    "device-link.jpg", "directory-tour-poster.jpg", "directory-tour.mp4",
    "directory-tour.zh.vtt", "fastcmd.png", "sample-logs.zip", "script-tour-poster.jpg",
    "script-tour.mp4", "script-tour.zh.vtt",
}
assert referenced_assets == assets, (assets - referenced_assets, referenced_assets - assets)
assert pages[ROOT / "parameters.html"].demos == {
    "text": "text", "multiline": "text", "integer": "text", "number": "text",
    "boolean": "choice", "choice": "choice", "radio": "choice",
    "file": "path", "dir": "path", "secret": "path",
}
parameters = (ROOT / "parameters.html").read_text(encoding="utf-8")
parameter_page = pages[ROOT / "parameters.html"]
assert parameter_page.tablist["id"] == "type-list"
assert parameter_page.tablist["aria-orientation"] == "vertical"
assert list(parameter_page.tabs) == list(parameter_page.demos)
for index, (name, tab) in enumerate(parameter_page.tabs.items()):
    panel = parameter_page.panels[name]
    assert tab["data-group"] == panel["data-group"]
    assert tab["aria-controls"] == panel["id"] and panel["aria-labelledby"] == tab["id"]
    assert panel["role"] == "tabpanel"
    assert tab["aria-selected"] == ("true" if index == 0 else "false")
    assert tab["tabindex"] == ("0" if index == 0 else "-1")
    assert "hidden" not in tab and ("hidden" in panel) == (index != 0)
assert "param-workbench-grid" in parameters and "param-grid" not in parameters
assert "data-prev disabled" in parameters and "data-next" in parameters
assert 'id="type-position" role="status">1 / 10' in parameters
param_css = (ROOT / "parameters-visual.css").read_text(encoding="utf-8")
assert re.search(r"grid-template-columns:\s*280px\s+minmax\(0,\s*1fr\)", param_css)
assert re.search(r"@media\s*\(max-width:\s*860px\)\s*\{[^@]*?overflow-x:\s*auto", param_css)
assert {"basics", "types", "reuse", "escaping"} <= pages[ROOT / "parameters.html"].ids
assert "pVal" not in parameters and "multi-select" not in parameters
assert "同一个参数多处引用" in parameters
guide = (ROOT / "guide.html").read_text(encoding="utf-8")
for page in (home, guide):
    for term in ("联调工作台", "Ctrl+Shift+R", "Ctrl+Alt+K", "FFmpeg", "ADB", "scrcpy"):
        assert term in page, term
assert {"install", "terminal-guide", "scripts-guide", "settings-guide", "features", "faq",
        "feature-search", "feature-list"} <= pages[ROOT / "guide.html"].ids
assert not re.search(r"<video\b|data-tour-trigger|tour-dialog|tour-captions|\.mp4", guide)
assert len(re.findall(r'<article[^>]*class="shot-card', guide)) == 5
assert len(re.findall(r"<details\b[^>]*\bopen\b", guide)) == 0
for name, (width, height) in focus_sizes.items():
    original = f"assets/screenshots/{name}.jpg"
    focus = f"assets/screenshots/{name}-focus.jpg"
    assert re.search(
        rf'<a class="screenshot-link" href="{re.escape(original)}" data-screenshot[^>]*>\s*'
        rf'<img src="{re.escape(focus)}" width="{width}" height="{height}"(?=\s|>)', guide
    ), name
    assert f'src="{original}"' not in guide
for screenshot in screenshots:
    assert (ROOT / "assets" / screenshot).stat().st_size > 10240
assert re.findall(r'<figure class="compare-shot">\s*<img src="([^"]+)" width="(\d+)" height="(\d+)"', problems.group(1)) == [
    ("assets/screenshots/terminal-add-script-focus.jpg", "600", "420"),
    ("assets/screenshots/form-default-focus.jpg", "760", "280"),
    ("assets/screenshots/console-output-focus.jpg", "680", "284"),
    ("assets/screenshots/share-clipboard-focus.jpg", "688", "240"),
    ("assets/screenshots/import-script-focus.jpg", "710", "215"),
]
collaboration = re.findall(r'<article class="card comparison"[^>]*>(.*?)</article>', problems.group(1), re.S)[-1]
after = collaboration.split('<div class="after">', 1)[1]
share_steps = re.search(r'<div class="compare-share-steps">(.*?)</div>', after, re.S).group(1)
assert re.findall(r'<figcaption>(.*?)</figcaption>', share_steps) == [
    "01 一键分享 · 自动剥离默认值",
    "02 同事导入 · 敏感参数留空待填",
]
assert re.findall(r'<img src="([^"]+)"', share_steps) == [
    "assets/screenshots/share-clipboard-focus.jpg", "assets/screenshots/import-script-focus.jpg",
]
badges = re.search(r'<div class="compare-badges">(.*?)</div>', after, re.S).group(1)
assert re.findall(r'<span\b[^>]*>(.*?)</span>', badges) == ["@secret 脱敏", "分享剥离默认值", "Python Doctor 依赖检查"]
assert not re.search(r'<svg\b|compare-shield', after)
assert_copy(r'<p>(.*?)</p>', "@secret 参数会遮罩，分享自动剥离参数默认值；源码里的硬编码密钥仍需自己检查。", after)
product_css = (ROOT / "product.css").read_text(encoding="utf-8")
assert re.search(r'\.compare-share-steps\s*\{[^}]*grid-template-columns:\s*minmax\(0,\s*1fr\)', product_css)
for css_file, selector in (("product.css", ".compare-shot img"), ("guide-hub.css", ".screenshot-link img")):
    css = (ROOT / css_file).read_text(encoding="utf-8")
    rule = re.search(rf"{re.escape(selector)}\s*\{{([^}}]+)\}}", css).group(1)
    assert re.search(r"height:\s*auto\b", rule) and re.search(r"object-fit:\s*contain\b", rule)
    assert "aspect-ratio" not in rule
assert '<dialog class="screenshot-dialog"' in guide

# Decode the actual images; verify dimensions and luminance variation, not merely the JPEG header.
# On Windows, System.Drawing needs no additional install. On other platforms use Pillow or FFmpeg.
def screenshot_stats(path):
    try:
        from PIL import Image
    except ImportError:
        pass
    else:
        with Image.open(path) as img:
            pixels = list(img.convert("L").getdata())
            return *img.size, statistics.mean(pixels), statistics.pvariance(pixels)
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        exe = ROOT.parents[1] / "build/ci-test-ffmpeg/ffmpeg.exe"
        if exe.is_file():
            ffmpeg = str(exe)
    if ffmpeg:
        result = subprocess.run(
            [ffmpeg, "-hide_banner", "-i", str(path), "-frames:v", "1", "-pix_fmt", "gray", "-f", "rawvideo", "-"],
            check=True, capture_output=True,
        )
        match = re.search(rb"Video: mjpeg.*? (\d+)x(\d+)(?=[,\s])", result.stderr)
        assert match, path
        width, height = map(int, match.groups())
        assert len(result.stdout) == width * height, path
        return width, height, statistics.mean(result.stdout), statistics.pvariance(result.stdout)
    if sys.platform == "win32":
        # Sample every fourth pixel using the built-in Windows JPEG decoder.
        script = """
Add-Type -AssemblyName System.Drawing
$image = [System.Drawing.Bitmap]::new($env:FASTCMD_SCREENSHOT)
try {
    $sum = 0.0; $squares = 0.0; $n = 0
    for ($y=0; $y -lt $image.Height; $y+=4) {
        for ($x=0; $x -lt $image.Width; $x+=4) {
            $pixel = $image.GetPixel($x,$y)
            $v = 0.299*$pixel.R + 0.587*$pixel.G + 0.114*$pixel.B
            $sum += $v; $squares += $v*$v; $n++
        }
    }
    $mean = $sum/$n
    ConvertTo-Json -InputObject @($image.Width, $image.Height, $mean, ($squares/$n-$mean*$mean)) -Compress
} finally { $image.Dispose() }
"""
        import os
        result = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
            check=True, capture_output=True, text=True,
            env={**os.environ, "FASTCMD_SCREENSHOT": str(path)},
        )
        return json.loads(result.stdout)
    raise RuntimeError("Screenshot verification requires Pillow or FFmpeg")


for screenshot in sorted(screenshots):
    width, height, mean, variance = screenshot_stats(ROOT / "assets" / screenshot)
    assert (width, height) == screenshots[screenshot], (screenshot, width, height)
    assert 12 < mean < 243 and variance > 30, (screenshot, mean, variance)
    print(f"  {screenshot}: {width}×{height}, luminance mean={mean:.1f}, variance={variance:.1f}")

assert not (ROOT / "styles.css").exists() and not (ROOT / "guides-product.css").exists()

for css in ROOT.glob("*.css"):
    for ref in re.findall(r"url\(\s*['\"]?([^)'\"]+)['\"]?\s*\)", css.read_text(encoding="utf-8")):
        if not urlsplit(ref).scheme:
            assert (css.parent / ref).is_file(), (css, ref)
        checks += 1

source = (ROOT / "tour-captions.js").read_text(encoding="utf-8")
mirror = json.loads(re.search(r"const cues = (\{.*?\});", source, re.S).group(1))


def seconds(timestamp):
    h, m, s = timestamp.split(":")
    return 3600 * int(h) + 60 * int(m) + float(s)


cue_count = 0
for path in sorted((ROOT / "assets").glob("*.zh.vtt")):
    film = path.name.removesuffix(".zh.vtt")
    blocks = path.read_text(encoding="utf-8").strip().split("\n\n")
    assert blocks[0] == "WEBVTT"
    cues = []
    for block in blocks[1:]:
        timing, *lines = block.splitlines()
        start, end, *settings = timing.replace(" --> ", " ").split()
        cues.append([seconds(start), seconds(end), "\n".join(lines), " ".join(settings)])
    assert cues == mirror[film], (path, "VTT/local caption mismatch")
    cue_count += len(cues)
    assert all(start < end for start, end, *_ in cues)

assert set(mirror) == {p.name.removesuffix(".zh.vtt") for p in (ROOT / "assets").glob("*.zh.vtt")}
assert all(route in home for route in ROUTES)
staging = ROOT / ".pages-static"
if staging.is_dir():
    assert {path.name for path in staging.glob("*.html")} == {path.name for path in pages} | {"manual.html"}
    assert (staging / "manual.html").read_bytes() == MANUAL.read_bytes()
    assert {path.relative_to(staging / "assets").as_posix() for path in (staging / "assets").rglob("*") if path.is_file()} == assets
    public = [*pages, *ROOT.glob("*.js"), *ROOT.glob("*.css"), ROOT / "_routes.json"]
    for path in [*public, *(ROOT / "assets" / image for image in assets)]:
        expected = path.read_bytes()
        if path in pages:
            expected = expected.replace(f'href="{MANUAL_HREF}'.encode(), b'href="manual.html')
        assert (staging / path.relative_to(ROOT)).read_bytes() == expected, ("Stale static output", path)
print(f"PASS: {len(pages)} pages, {len(manual.chapters)} manual chapters, {checks} references, {len(mirror)} caption tracks / {cue_count} cues, {len(previews)} manual previews, {len(screenshots)} decoded screenshots and copy rules.")


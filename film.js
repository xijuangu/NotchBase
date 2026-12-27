'use strict';

// The preview and full film never play together. Only a visitor's request
// attaches the full film, its poster and its two text tracks.
function setupPreview(loop) {
  const button = document.getElementById('loop-toggle');
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const data = matchMedia('(prefers-reduced-data: reduce)');
  const network = navigator.connection;
  const saveData = () => network?.saveData || data.matches;
  const conserve = () => motion.matches || saveData();
  let enabled = !conserve();
  let visible = false;
  let modal = false;
  let leaving = false;

  function describe(playing) {
    button.dataset.playing = String(playing);
    button.setAttribute('aria-label', playing ? '暂停无声预览' : '播放无声预览');
    button.querySelector('span').textContent = playing ? '暂停' : '播放';
  }
  function blocked() {
    enabled = false;
    describe(false);
  }
  function sync() {
    if (!visible || !enabled || modal || document.hidden || leaving) {
      loop.pause();
      return;
    }
    if (!loop.hasAttribute('src')) {
      const small = matchMedia('(max-width: 720px)').matches || saveData();
      loop.muted = true;
      loop.src = small ? loop.dataset.small : loop.dataset.wide;
    }
    if (loop.paused) loop.play().catch(error => {
      if (error.name !== 'AbortError') blocked();
    });
  }
  function preferencesChanged() {
    if (conserve()) {
      enabled = false;
      sync();
    }
  }
  button.hidden = false;
  describe(false);
  button.addEventListener('click', () => {
    enabled = loop.paused;
    if (enabled && loop.error) loop.load();
    sync();
  });
  loop.addEventListener('playing', () => describe(true));
  loop.addEventListener('pause', () => describe(false));
  loop.addEventListener('error', () => {
    blocked();
    loop.removeAttribute('src');
    loop.load();
  });
  loop.addEventListener('timeupdate', () => {
    button.style.setProperty('--played', String(loop.currentTime / loop.duration || 0));
  });
  for (const preference of [motion, data, network]) {
    preference?.addEventListener?.('change', preferencesChanged);
  }
  document.addEventListener('visibilitychange', sync);
  addEventListener('pagehide', () => { leaving = true; sync(); });
  addEventListener('pageshow', () => { leaving = false; sync(); });
  if ('IntersectionObserver' in window) {
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.intersectionRatio >= 0.20;
      sync();
    }, {threshold: [0, 0.20]});
    observer.observe(loop);
  } else {
    visible = true;
    enabled = false;
  }
  return open => { modal = open; sync(); };
}

function createTheatre(url, onModal) {
  const dialog = document.createElement('dialog');
  dialog.id = 'cinema';
  dialog.setAttribute('aria-labelledby', 'movie-title');
  dialog.innerHTML = `
    <div class="film-head">
      <strong id="movie-title">你的屏幕顶部，由你定义。</strong>
      <span>00:54</span>
      <button type="button" aria-label="关闭影片" autofocus>
        <svg class="icon" aria-hidden="true"><use href="#icon-close"></use></svg>
      </button>
    </div>
    <video id="movie" width="1920" height="1080" preload="none" playsinline controls
           aria-label="NotchBase 产品影片" aria-describedby="synopsis">
      <track kind="captions" srclang="zh-CN" label="中文 · 画面与声音">
      <track kind="chapters" srclang="zh-CN" label="章节">
    </video>
    <p class="visually-hidden" id="synopsis">影片配有音乐和操作音效。从海报插画中提取颜色，打开项目，开始专注。
      在 Windows 上穿过常驻条点击浏览器标签。在 Mac 上调整布局、安装世界时钟，让 AI 编程助手把待办做成分组清单。</p>
    <div class="film-error" role="status" hidden>影片加载失败。
      <a>直接打开影片</a><button type="button">重试</button>
    </div>
    <div class="chapters" role="group" aria-label="跳转到影片章节">
      <button type="button" data-time="0">取色板</button>
      <button type="button" data-time="5.25">项目与计时</button>
      <button type="button" data-time="14.8">自由布局</button>
      <button type="button" data-time="24.55">AI 做模块</button>
      <button type="button" data-time="35.24">分组清单</button>
      <button type="button" data-time="43.94">双端展示</button>
    </div>
    <div class="film-end" hidden>
      <a>试用分组清单</a>
      <a>下载 NotchBase</a>
      <button type="button">再看一遍</button>
    </div>`;
  document.body.append(dialog);
  const video = dialog.querySelector('video');
  const chapterBar = dialog.querySelector('.chapters');
  const chapters = [...chapterBar.querySelectorAll('[data-time]')];
  const end = dialog.querySelector('.film-end');
  const home = new URL('../', url);
  if (hasPlatform) home.searchParams.set('platform', platform);
  for (const [i, link] of [...end.querySelectorAll('a')].entries()) {
    const target = new URL(home);
    if (i === 0) target.searchParams.set('demo', 'list');
    target.hash = i === 0 ? 'try' : 'download';
    link.href = target;
    link.addEventListener('click', () => dialog.close());
  }
  function showEnd(complete) {
    chapterBar.hidden = complete;
    end.hidden = !complete;
  }
  end.querySelector('button').addEventListener('click', () => {
    play(0);
    video.focus({preventScroll:true});
  });
  video.addEventListener('ended', () => showEnd(true));
  video.addEventListener('play', () => showEnd(false));
  const error = dialog.querySelector('.film-error');
  const asset = name => new URL('NotchBase-2.10.1-' + name, url).href;
  video.poster = asset('Cover.webp');
  error.querySelector('a').href = url;
  for (const track of video.querySelectorAll('track')) {
    track.src = asset(track.kind + '.zh-CN.vtt');
  }

  let pending = 0;
  function highlight(time) {
    const active = chapters.filter(item => Number(item.dataset.time) <= time).pop();
    for (const item of chapters) {
      if (item === active) item.setAttribute('aria-current', 'true');
      else item.removeAttribute('aria-current');
    }
  }
  function seek() {
    if (pending !== null && video.readyState >= 1) {
      video.currentTime = pending;
      pending = null;
    }
  }
  function play(time) {
    showEnd(false);
    pending = time;
    highlight(time);
    error.hidden = true;
    if (!video.hasAttribute('src')) video.src = url;
    else if (video.error) video.load();
    seek();
    // When autoplay is restricted, the native play button stays available.
    video.play().catch(() => { if (video.error) error.hidden = false; });
  }
  video.addEventListener('loadedmetadata', seek);
  video.addEventListener('timeupdate', () => highlight(pending ?? video.currentTime));
  video.addEventListener('error', () => { error.hidden = false; });
  error.querySelector('button').addEventListener('click', () => play(pending ?? video.currentTime));
  for (const item of chapters) {
    item.addEventListener('click', () => play(Number(item.dataset.time)));
  }
  dialog.querySelector('.film-head button').addEventListener('click', () => dialog.close());
  dialog.addEventListener('click', e => { if (e.target === dialog) dialog.close(); });
  dialog.addEventListener('close', () => {
    video.pause();
    onModal(false);
  });
  document.addEventListener('visibilitychange', () => { if (document.hidden) video.pause(); });
  addEventListener('pagehide', () => video.pause());
  return time => {
    onModal(true);
    dialog.showModal();
    play(time);
  };
}

function setupFilm() {
  const loop = document.getElementById('loop');
  const onModal = loop ? setupPreview(loop) : () => {};
  if (!window.HTMLDialogElement?.prototype.showModal) return;
  let show;
  for (const link of document.querySelectorAll('a[data-start]')) {
    link.addEventListener('click', e => {
      if (e.defaultPrevented || e.button || e.metaKey || e.shiftKey || e.altKey || e.ctrlKey) return;
      e.preventDefault();
      show ??= createTheatre(link.href.split('#')[0], onModal);
      show(Number(link.dataset.start));
    });
  }
}

setupFilm();

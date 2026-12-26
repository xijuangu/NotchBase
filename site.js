'use strict';

const notice = document.querySelector('.notice');
let toastTimer;
function announce(message) {
  window.clearTimeout(toastTimer);
  notice.textContent = message;
  toastTimer = window.setTimeout(() => { notice.textContent = ''; }, 2500);
}

async function copyText(button) {
  const color = button.dataset.ink || button.dataset.value;
  const source = color ? document.querySelector(button.dataset.ink ? '#ink' : '#palette-value')
    : document.getElementById(button.dataset.copy);
  const value = color || source.textContent.trim();
  try {
    await navigator.clipboard.writeText(value);
    announce('已复制' + (color ? ' ' + color : button.dataset.label));
  } catch {
    if (color) source.textContent = color;
    const disclosure = source.closest('details');
    if (disclosure) disclosure.open = true;
    const selection = window.getSelection();
    const range = document.createRange();
    range.selectNodeContents(source);
    selection.removeAllRanges();
    selection.addRange(range);
    source.scrollIntoView({block: 'nearest'});
    announce('已选中文字，请手动复制');
  }
}
for (const button of document.querySelectorAll('[data-copy], [data-value], [data-ink]')) {
  button.addEventListener('click', () => copyText(button));
}

// Keep the installer URLs in the download section as the single source of truth.
function setupNavigation() {
  const header = document.querySelector('.mast');
  const menu = header.querySelector('.menu-button');
  const nav = header.querySelector('nav');
  const choose = document.querySelector('#alternative');
  const choices = document.querySelector('#choices');
  const primary = document.querySelector('.primary');
  const narrow = matchMedia('(max-width: 720px)');
  const platforms = ['mac', 'windows'];
  const installers = [...document.querySelectorAll('.platform .download')];
  for (const [i, name] of platforms.entries()) {
    choices.querySelector('[data-pick="' + name + '"]').href = installers[i].href;
  }
  const system = navigator.userAgentData?.platform || navigator.platform || '';
  const target = new URLSearchParams(location.search).get('platform');
  const likely = /^win/i.test(system) ? 'windows'
    : /^mac/i.test(system) && navigator.maxTouchPoints < 2 ? 'mac' : '';
  function choosePrimary(os) {
    if (!platforms.includes(os)) return;
    primary.href = installers[platforms.indexOf(os)].href;
    primary.querySelector('span').textContent = os === 'windows' ? '下载 Windows 版' : '下载 Mac 版';
    document.querySelector('.version-note a').textContent =
      choices.querySelector('[data-pick="' + os + '"] small').textContent;
  }
  choosePrimary(platforms.includes(target) ? target : likely);
  document.querySelectorAll('[data-platform]').forEach(button => {
    button.addEventListener('click', () => choosePrimary(button.dataset.platform));
  });

  function disclose(button, panel, open) {
    button.setAttribute('aria-expanded', String(open));
    panel.hidden = !open;
  }
  function setMode() {
    menu.hidden = !narrow.matches;
    disclose(menu, nav, !narrow.matches);
  }
  setMode();
  narrow.addEventListener('change', setMode);
  choose.hidden = false;

  for (const [button, panel] of [[menu,nav], [choose,choices]]) {
    button.addEventListener('click', () => disclose(button, panel, panel.hidden));
    document.addEventListener('keydown', e => {
      if (!panel.hidden && !button.hidden && e.key === 'Escape') {
        disclose(button, panel, false);
        button.focus({preventScroll:true});
      }
    });
    for (const event of ['click','focusin']) {
      document.addEventListener(event, e => {
        if (button.hidden || panel.hidden || button.contains(e.target)) return;
        if (!panel.contains(e.target) || (event === 'click' && e.target.closest('a'))) {
          disclose(button, panel, false);
        }
      });
    }
  }
}

function setupFilm() {
  const dialog = document.querySelector('#cinema');
  const video = document.querySelector('#movie');
  const caption = video.querySelector('track');
  const problem = dialog.querySelector('.problem');
  const chapters = [...dialog.querySelectorAll('.chapter')];
  const editions = [...dialog.querySelectorAll('.cuts button')];
  let lastChoice, pending, short, attempt = 0;
  function highlight() {
    const active = short || !problem.hidden ? null :
      chapters.findLast(button => Number(button.dataset.start) <= video.currentTime + 0.05);
    for (const chapter of chapters) {
      if (chapter === active) chapter.setAttribute('aria-current', 'true');
      else chapter.removeAttribute('aria-current');
    }
  }
  function jump() {
    if (pending == null || video.readyState < 1) return;
    video.currentTime = pending;
    pending = null;
    highlight();
  }
  function failed() {
    if (dialog.open) {
      problem.hidden = false;
      highlight();
    }
  }
  function play(button) {
    const current = ++attempt;
    lastChoice = button;
    short = button.hasAttribute('data-short');
    const source = short ? 'shortSrc' : 'src';
    const file = video.dataset[source];
    if (typeof dialog.showModal !== 'function') {
      location.href = file;
      return;
    }
    if (!dialog.open) dialog.showModal();
    if (video.getAttribute('src') !== file || video.error || !problem.hidden) {
      video.setAttribute('aria-label', short ? 'NotchBase 精华短片' : 'NotchBase 宣传片《潮汐》');
      caption.src = caption.dataset[source];
      video.src = file;
      video.load();
    }
    problem.hidden = true;
    for (const edition of editions) {
      edition.setAttribute('aria-pressed', String(edition.hasAttribute('data-short') === short));
    }
    pending = Number(button.dataset.start || 0);
    jump();
    video.play().catch(error => {
      if (current === attempt && !['AbortError', 'NotAllowedError'].includes(error.name)) failed();
    });
    video.focus({preventScroll:true});
  }
  document.querySelectorAll('[data-start],[data-short]').forEach(button => {
    button.addEventListener('click', () => play(button));
  });
  video.addEventListener('loadedmetadata',jump);
  video.addEventListener('timeupdate',highlight);
  video.addEventListener('error',failed);
  dialog.querySelector('.retry').addEventListener('click', () => play(lastChoice));
  dialog.querySelector('.dismiss').addEventListener('click', () => dialog.close());
  dialog.addEventListener('click', e => {
    if (e.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (e.clientX < rect.left || e.clientX > rect.right || e.clientY < rect.top || e.clientY > rect.bottom) dialog.close();
  });
  dialog.addEventListener('close', () => {
    ++attempt;
    pending = null;
    video.pause();
  });
}

setupNavigation();
setupFilm();

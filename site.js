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

// An explicit OS choice follows the visitor between guides, including the
// install links on the homepage. No cookies or device settings are used.
const requestedPlatform = new URLSearchParams(location.search).get('platform');
const hasPlatform = ['mac', 'windows'].includes(requestedPlatform);
const system = navigator.userAgentData?.platform || navigator.platform || '';
const platform = hasPlatform ? requestedPlatform : /^win/i.test(system) ? 'windows'
  : /^mac/i.test(system) && navigator.maxTouchPoints < 2 ? 'mac' : '';
const siteRoot = new URL('.', document.currentScript.src);
const platformLinks = [...document.querySelectorAll('a[href]:not([href^="#"])')].filter(link => {
  const url = new URL(link.href);
  const local = url.origin === siteRoot.origin;
  const page = url.pathname === siteRoot.pathname || url.pathname.startsWith(siteRoot.pathname + 'docs/');
  return local && page && !url.searchParams.has('platform');
});
function keepPlatform(os) {
  for (const link of platformLinks) {
    const target = new URL(link.href);
    target.searchParams.set('platform', os);
    link.href = target;
  }
}
if (hasPlatform) keepPlatform(requestedPlatform);

function setupDownloads() {
  const choose = document.querySelector('#alternative');
  if (!choose) return;
  const choices = document.querySelector('#choices');
  const primary = document.querySelector('.primary');
  const installers = document.querySelectorAll('.platform .download');
  for (const [i, os] of ['mac', 'windows'].entries()) {
    const link = choices.querySelector('[data-pick="' + os + '"]');
    link.href = installers[i].href;
    if (os !== platform) continue;
    primary.href = link.href;
    primary.querySelector('span').textContent = os === 'windows' ? '下载 Windows 版' : '下载 Mac 版';
    document.querySelector('.version-note a').textContent = link.querySelector('small').textContent;
  }
  for (const item of document.querySelectorAll('.reasons [data-os]')) {
    item.hidden = item.dataset.os !== (platform || 'mac');
  }
  choose.hidden = false;
}

function setupNavigation() {
  const header = document.querySelector('.mast');
  const menu = header.querySelector('.menu-button');
  if (!menu) return;
  const nav = header.querySelector('nav');
  const narrow = matchMedia('(max-width: 720px)');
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

  for (const button of document.querySelectorAll('.menu-button, #alternative')) {
    const panel = document.getElementById(button.getAttribute('aria-controls'));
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

setupDownloads();
setupNavigation();

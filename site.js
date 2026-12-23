'use strict';

const cover = document.querySelector('.cover');
const theatre = document.querySelector('.theatre');
const movie = document.querySelector('#movie');
const caption = movie.querySelector('track');
const dismiss = document.querySelector('.dismiss');
const problem = document.querySelector('.problem');
const chapters = [...document.querySelectorAll('.chapter')];
let isShort = false;
let returnTo;
let lastChoice;
let playAttempt = 0;
let pendingStart = 0;

function markChapter() {
  const current = movie.currentTime;
  const active = !isShort && !theatre.hidden && problem.hidden && !movie.error
    ? chapters.findLast(button => Number(button.dataset.start) <= current + 0.05)
    : null;
  for (const button of chapters) {
    if (button === active) button.setAttribute('aria-current', 'true');
    else button.removeAttribute('aria-current');
  }
}

function revealError() {
  if (theatre.hidden) return;
  problem.hidden = false;
  markChapter();
}

function seekWhenReady() {
  if (pendingStart == null || movie.readyState < 1) return;
  movie.currentTime = pendingStart;
  pendingStart = null;
  markChapter();
}

function playFrom(button) {
  const attempt = ++playAttempt;
  const short = button.hasAttribute('data-short');
  const start = Number(button.dataset.start || 0);
  const needsReload = !problem.hidden || movie.error || movie.networkState === HTMLMediaElement.NETWORK_NO_SOURCE;
  if (theatre.hidden) returnTo = button;
  lastChoice = button;
  problem.hidden = true;
  cover.hidden = true;
  theatre.hidden = false;

  if (isShort !== short || needsReload) {
    isShort = short;
    const file = isShort ? 'tide-short' : 'tide';
    caption.src = 'assets/' + file + '.vtt';
    movie.src = 'assets/' + file + '.mp4';
    movie.setAttribute('aria-label', isShort ? 'NotchBase 精华短片，15 秒' : 'NotchBase 宣传片《潮汐》，58 秒');
    movie.load();
  }
  if (!movie.getAttribute('poster')) movie.poster = 'assets/cover.jpg';
  pendingStart = start;
  seekWhenReady();
  movie.play().catch(error => {
    if (attempt !== playAttempt || error.name === 'AbortError') return;
    if (error.name !== 'NotAllowedError') revealError();
  });
  movie.focus({preventScroll: true});
  theatre.scrollIntoView({block: 'nearest'});
}

function closeFilm() {
  ++playAttempt;
  movie.pause();
  pendingStart = null;
  theatre.hidden = true;
  cover.hidden = false;
  markChapter();
  returnTo?.focus({preventScroll: true});
  cover.scrollIntoView({block: 'nearest'});
}

for (const button of document.querySelectorAll('[data-start], [data-short]')) {
  button.addEventListener('click', () => playFrom(button));
}
movie.addEventListener('loadedmetadata', seekWhenReady);
movie.addEventListener('timeupdate', markChapter);
movie.addEventListener('error', revealError);
document.querySelector('.retry').addEventListener('click', () => playFrom(lastChoice));
dismiss.addEventListener('click', closeFilm);
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && !theatre.hidden && !document.fullscreenElement && !movie.webkitDisplayingFullscreen) {
    closeFilm();
  }
});

// Do not leave the soundtrack playing after someone scrolls to the download section.
if ('IntersectionObserver' in window) {
  const viewport = new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting && !theatre.hidden && !document.fullscreenElement &&
        !document.pictureInPictureElement && !movie.webkitDisplayingFullscreen && !movie.paused) {
      movie.pause();
    }
  });
  viewport.observe(theatre);
}

const notice = document.querySelector('.notice');
let toastTimer;
function announce(message) {
  window.clearTimeout(toastTimer);
  notice.textContent = message;
  toastTimer = window.setTimeout(() => { notice.textContent = ''; }, 2500);
}

async function copyText(button) {
  const color = button.dataset.value;
  const source = color ? document.querySelector('#palette-value') : document.getElementById(button.dataset.copy);
  const value = color || source.textContent.trim();
  try {
    await navigator.clipboard.writeText(value);
    announce('已复制' + (color ? ' ' + color : button.dataset.label));
  } catch {
    if (color) source.textContent = color;
    const range = document.createRange();
    range.selectNodeContents(source);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    source.scrollIntoView({block: 'nearest'});
    announce('已选中文字，请手动复制');
  }
}

for (const button of document.querySelectorAll('[data-copy], [data-value]')) {
  button.addEventListener('click', () => copyText(button));
}

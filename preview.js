'use strict';

// A small, in-page trial. No account connection, system notification or saved tasks.
function setupDemo(demo) {
  const find = id => demo.querySelector('#' + id);
  const panel = find('demo-panel');
  const compact = find('reveal');
  const notice = find('demo-notice');
  const choices = [...demo.querySelectorAll('button[aria-controls^="try-"]')];
  const tasks = [...demo.querySelectorAll('.tasks input')];
  let returnTo, clearNotice;

  function page(id, share = true) {
    choices.forEach(button => {
      const target = button.getAttribute('aria-controls');
      const active = target === id;
      button.setAttribute('aria-pressed', String(active));
      find(target).hidden = !active;
    });
    if (share && location.protocol !== 'file:') {
      const url = new URL(location.href);
      if (id === 'try-tools') url.searchParams.delete('demo');
      else url.searchParams.set('demo', id.slice(4));
      url.hash = '';
      history.replaceState(history.state, '', url);
    }
  }

  function toggle(open, keyboard = false) {
    clearTimeout(clearNotice);
    notice.hidden = true;
    compact.hidden = open;
    panel.hidden = !open;
    compact.setAttribute('aria-expanded', String(open));
    if (keyboard) (open ? find('minimise') : compact).focus({preventScroll:true});
  }

  function notify(text, target) {
    clearTimeout(clearNotice);
    returnTo = target;
    notice.querySelector('span').textContent = text;
    find('demo-status').textContent = text;
    notice.hidden = false;
    clearNotice = setTimeout(() => {
      if (notice === document.activeElement) {
        notice.addEventListener('blur', () => { notice.hidden = true; }, {once:true});
      } else {
        notice.hidden = true;
      }
    }, 6000);
  }

  const link = new URL(location.href);
  const requested = 'try-' + link.searchParams.get('demo');
  if (choices.some(button => button.getAttribute('aria-controls') === requested)) page(requested, false);
  choices.forEach(button => {
    button.addEventListener('click', () => {
      page(button.getAttribute('aria-controls'));
      toggle(true);
    });
  });
  find('minimise').addEventListener('click', e => toggle(false, !e.detail));
  compact.addEventListener('click', e => toggle(true, !e.detail));
  notice.addEventListener('click', e => {
    page(returnTo);
    toggle(true, !e.detail);
  });

  const length = find('try-length');
  const start = find('try-start');
  const reset = find('try-reset');
  const trial = find('trial');
  const faces = demo.querySelectorAll('.clock-face, .compact-time');
  let remaining = Number(length.value), deadline = 0, tick, trialMode = false;
  function renderTime() {
    clearTimeout(tick);
    if (deadline) {
      remaining = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
      if (remaining === 0) {
        deadline = 0;
        notify('专注结束 · 再来一轮？', 'try-tools');
      } else if (!document.hidden) {
        tick = setTimeout(renderTime, Math.max(50, deadline - Date.now() - (remaining - 1) * 1000 + 12));
      }
    }
    const time = [Math.floor(remaining / 60), remaining % 60].map(v => String(v).padStart(2, '0')).join(':');
    faces.forEach(face => { face.textContent = time; });
    const changed = remaining !== Number(length.value);
    length.disabled = !!deadline;
    reset.hidden = !changed && !deadline;
    trial.hidden = changed || !!deadline || length.value === '5';
    start.textContent = deadline ? '暂停' : !remaining ? '再来一次' : changed ? '继续' : '开始专注';
    compact.setAttribute('aria-label', '展开演示面板，计时 ' + time);
  }
  function resetTime() {
    trialMode = false;
    deadline = 0;
    remaining = Number(length.value);
    if (returnTo === 'try-tools') notice.hidden = true;
    renderTime();
  }
  function startTimer(keyboard) {
    deadline = Date.now() + 1000 * (remaining || (trialMode ? 5 : Number(length.value)));
    toggle(false, keyboard);
    renderTime();
  }
  trial.addEventListener('click', e => {
    trialMode = true;
    remaining = 5;
    startTimer(!e.detail);
  });
  start.addEventListener('click', e => {
    if (deadline) {
      remaining = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
      deadline = 0;
      renderTime();
    } else {
      startTimer(!e.detail);
    }
  });
  length.addEventListener('change',resetTime);
  reset.addEventListener('click', () => {
    resetTime();
    start.focus({preventScroll:true});
  });
  document.addEventListener('visibilitychange', () => { if (deadline) renderTime(); });

  for (const ink of demo.querySelectorAll('[data-ink]')) {
    for (const event of ['pointerenter', 'focus', 'click']) {
      ink.addEventListener(event, () => { find('ink').textContent = ink.dataset.ink; });
    }
  }
  function countTasks() {
    const count = tasks.filter(input => !input.checked).length;
    find('left').textContent = count;
    find('tasks-note').textContent = count ? '勾完最后一项，看看顶部的提醒' : '全部完成';
    if (count === 0) notify('分组清单 · 3 项全部完成', 'try-list');
    else if (returnTo === 'try-list') notice.hidden = true;
  }
  tasks.forEach(input => input.addEventListener('change', countTasks));
  find('restore-tasks').addEventListener('click', () => {
    tasks.forEach(input => { input.checked = input.defaultChecked; });
    countTasks();
  });
  renderTime();
  countTasks();
  demo.hidden = false;
}
setupDemo(document.querySelector('.desk-demo'));

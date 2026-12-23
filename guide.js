'use strict';

// Both the walkthrough and the build example follow the same platform choice.
function setupGuide() {
  const url = new URL(location.href);
  const choices = document.querySelectorAll('[data-platform]');
  const requested = url.searchParams.get('platform');
  const system = navigator.userAgentData?.platform || navigator.platform || '';
  const initial = ['mac', 'windows'].includes(requested)
    ? requested : /^Win/i.test(system) ? 'windows' : 'mac';

  function showPlatform(os) {
    for (const button of choices) {
      button.setAttribute('aria-pressed', String(button.dataset.platform === os));
    }
    for (const section of document.querySelectorAll('[data-os]')) {
      section.hidden = section.dataset.os !== os;
    }
    for (const row of document.querySelectorAll('[data-mac-extra]')) {
      row.hidden = os !== 'mac';
    }
  }
  showPlatform(initial);
  for (const group of document.querySelectorAll('.platforms-choice')) group.hidden = false;
  for (const button of choices) {
    button.addEventListener('click', () => {
      showPlatform(button.dataset.platform);
      if (location.protocol === 'file:') return;
      const link = new URL(location.href);
      link.searchParams.set('platform', button.dataset.platform);
      history.replaceState(history.state, '', link);
    });
  }

  const narrow = window.matchMedia('(max-width: 720px)');
  for (const tour of document.querySelectorAll('.tour')) {
    const steps = tour.querySelectorAll('.tour-step');
    let current = steps[0];
    function selectStep(next) {
      current = next;
      for (const step of steps) {
        const active = step === current;
        step.setAttribute('aria-expanded', String(active));
        step.setAttribute('aria-disabled', String(active && !narrow.matches));
        document.getElementById(step.getAttribute('aria-controls')).hidden = !active;
      }
    }
    selectStep(current);
    narrow.addEventListener('change', () => selectStep(current || steps[0]));
    for (const button of steps) {
      button.addEventListener('click', () => {
        if (button === current && !narrow.matches) return;
        selectStep(button === current ? null : button);
        if (narrow.matches) button.closest('.tour-stop').scrollIntoView({block: 'nearest'});
      });
    }
  }

  // Fragment links also work for the folded examples.
  function openExample() {
    const target = document.getElementById(location.hash.slice(1));
    if (target?.tagName === 'DETAILS') target.open = true;
  }
  window.addEventListener('hashchange', openExample);
  openExample();
}

function setupClock() {
  const clock = document.querySelector('.clock');
  const fields = [...clock.querySelectorAll('select')];
  const reset = document.querySelector('#reset-cities');
  const download = document.querySelector('#get-card');
  const originalURL = download.getAttribute('href');
  const formats = new Map();
  let timer;
  let visible = true;

  // The default download remains the exact shared card shipped with the app.
  const options = [...fields[0].options];
  for (const field of fields) {
    if (field !== fields[0]) field.replaceChildren(...options.map(option => option.cloneNode(true)));
    field.value = field.dataset.initial;
    field.addEventListener('change', refresh);
  }

  function updateTime() {
    window.clearTimeout(timer);
    if (!visible || document.hidden) return;
    const now = new Date();
    for (const field of fields) {
      const zone = field.selectedOptions[0].dataset.zone;
      if (!formats.has(zone)) {
        formats.set(zone, {
          day: new Intl.DateTimeFormat('zh-CN', {timeZone: zone, month: 'numeric', day: 'numeric'}),
          time: new Intl.DateTimeFormat('zh-CN', {timeZone: zone, hour: '2-digit', minute: '2-digit', hourCycle: 'h23'})
        });
      }
      const row = field.closest('.clock-row');
      row.querySelector('.clock-day').textContent = formats.get(zone).day.format(now);
      const time = row.querySelector('time');
      time.dateTime = now.toISOString();
      time.textContent = formats.get(zone).time.format(now);
    }
    timer = window.setTimeout(updateTime, 60000 - now.getTime() % 60000 + 50);
  }

  function refresh() {
    const keys = fields.map(field => field.value);
    for (const field of fields) {
      for (const option of field.options) {
        option.disabled = option.value !== field.value && keys.includes(option.value);
      }
    }
    const original = fields.every(field => field.value === field.dataset.initial);
    const items = fields.map(field => {
      const city = field.selectedOptions[0];
      return {kind: 'clock', title: city.textContent, value: city.dataset.zone};
    });
    const card = {
      format: 1,
      id: original ? 'dev.notchbase.worldclock' : 'org.example.time.' + keys.join('-'),
      title: original ? '世界时钟' : items.map(item => item.title).join(' · '),
      author: original ? 'NotchBase' : 'Example',
      version: 1,
      items
    };
    const source = JSON.stringify(card, null, 2) + '\n';
    reset.disabled = original;
    document.querySelector('#clock-title').textContent = card.title;
    document.querySelector('#card-code').textContent = source;
    download.download = original ? 'WorldClock.notchmodule' : 'Clock-' + keys.join('-') + '.notchmodule';
    download.href = original ? originalURL : 'data:application/octet-stream;charset=utf-8,' + encodeURIComponent(source);
    document.querySelector('#card-filename').textContent = download.download;
    updateTime();
  }

  reset.addEventListener('click', () => {
    for (const field of fields) field.value = field.dataset.initial;
    refresh();
    fields[0].focus({preventScroll: true});
    announce('已恢复上海、伦敦和纽约');
  });
  document.addEventListener('visibilitychange', updateTime);
  refresh();
  clock.hidden = false;
  if ('IntersectionObserver' in window) {
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      updateTime();
    });
    observer.observe(clock);
  }
  document.querySelector('.clock-hint').hidden = false;
  document.querySelector('#card-format').hidden = false;
}

setupGuide();
setupClock();

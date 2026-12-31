'use strict';

// Both the walkthrough and the build example follow the same platform choice.
function setupGuide() {
  const choices = document.querySelectorAll('[data-platform]');
  const updateBrief = document.querySelector('.brief-inputs') && setupBrief();
  const updateTransfer = document.querySelector('.transfer-controls') && setupTransfer();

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
    updateBrief?.(os);
    updateTransfer?.(os);
  }
  const linkedOS = location.hash.match(/^#(?:prompt|commands|palette|screen)-(mac|windows)\b/);
  showPlatform(linkedOS?.[1] || platform || 'mac');
  if (linkedOS) keepPlatform(linkedOS[1]);
  for (const group of document.querySelectorAll('.platforms-choice')) group.hidden = false;
  for (const button of choices) {
    button.addEventListener('click', () => {
      showPlatform(button.dataset.platform);
      keepPlatform(button.dataset.platform);
      if (location.protocol === 'file:') return;
      const link = new URL(location.href);
      if (/^#(?:prompt|commands|palette|screen)-(mac|windows)\b/.test(link.hash)) link.hash = '';
      link.searchParams.set('platform', button.dataset.platform);
      history.replaceState(history.state, '', link);
    });
  }

  const narrow = window.matchMedia('(max-width: 720px)');
  for (const tour of document.querySelectorAll('.tour')) {
    const steps = tour.querySelectorAll('.tour-step');
    let current = [...steps].find(step => '#' + step.getAttribute('aria-controls') === location.hash) || steps[0];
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
  function openExample(hash) {
    const target = document.getElementById(hash.slice(1));
    if (!target) return;
    for (let fold = target.closest('details'); fold; fold = fold.parentElement.closest('details')) {
      fold.open = true;
    }
  }
  // A second click on the current fragment won't fire hashchange.
  for (const link of document.querySelectorAll('a[href^="#"]')) {
    link.addEventListener('click', event => {
      if (!event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey) openExample(link.hash);
    });
  }
  window.addEventListener('hashchange', () => openExample(location.hash));
  openExample(location.hash);
}

// Keep the whole brief on this page. The copy button reads the visible text.
function setupBrief() {
  const fields = document.querySelector('.brief-inputs');
  const sample = document.querySelector('.brief-sample');
  const idea = fields.querySelector('#idea');
  const intent = fields.querySelector('#intent');
  const manual = fields.querySelector('#manual');
  const options = fields.querySelector('#custom-options');
  const indicator = fields.querySelector('#keep-status');
  const notices = fields.querySelector('#send-notice');
  const settings = fields.querySelector('#open-settings');
  const layout = fields.querySelector('#fit-card');
  const size = fields.querySelector('#ideal-size');
  const dimensions = [...size.querySelectorAll('input')];
  const prompt = sample.querySelector('#module-prompt');
  const copy = sample.querySelector('button');
  const error = sample.querySelector('#brief-error');
  const ideas = [...fields.querySelectorAll('.ideas [aria-pressed]')];
  const resume = fields.querySelector('#resume-idea');
  let draft = '';
  const prompts = [
    idea.defaultValue,
    '做一个喝水记录。点一次记一杯，误点能撤销，重启后保留记录。每天自动归零，可以设定每天的目标杯数。',
    '做一张纪念日倒数卡片。可以设置标题和日期，顶部显示还剩几天。到了当天提醒我一次，重开后保留日期。'
  ];
  let mac;

  function render() {
    ideas.forEach((button, i) => button.setAttribute('aria-pressed', String(idea.value === prompts[i])));
    const review = intent.value === 'review';
    const edit = intent.value === 'edit';
    const custom = manual.checked && !review;
    manual.closest('label').hidden = review;
    options.hidden = !custom;
    size.hidden = !custom || !layout.checked;
    const invalid = !size.hidden && dimensions.some(input =>
      !input.validity.valid || (input.value && !Number.isSafeInteger(input.valueAsNumber)));
    error.textContent = !idea.value.trim() ? '先写下你想做的事。' :
      custom && ![indicator, notices, settings, layout].some(item => item.checked) ? '请选择功能，或取消手动指定。' :
      invalid ? '宽高请填正整数。留空的尺寸跟随内容。' : '';
    copy.disabled = !!error.textContent;
    copy.querySelector('span').textContent = mac ? '复制 Mac 提示词' : '复制 Windows 提示词';
    if (copy.disabled) {
      prompt.textContent = '';
      return;
    }

    const os = mac ? 'Apple 芯片 Mac' : 'Windows 11 x64';
    const parts = [
      '我用 ' + os + ' 上的 NotchBase。' + (review ? '请只读评估下面的需求。' : edit ? '请在原项目上继续修改。' : '') + '\n' + idea.value.trim(),
      '先读开发包的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md，按需查该技能目录 references/ 下的 capabilities.md 和 patterns.md。'
    ];
    if (review) {
      parts.push('只给建议，保留文件和设置原样。对照已有用法与公开 SDK，指出能省步骤的设置、可复用的功能或可精简之处。按收益给出最值得做的改进和试用方法。');
      prompt.textContent = parts.join('\n\n');
      return;
    }
    if (edit) parts.push('先读现有实现和用户选择，保留标识、署名、配置和数据，只改本次要求。');
    if (!custom) {
      parts.push('先看现有模块或设置能否满足，能解决就给操作步骤。需要另做时，固定文字、时钟和网页可用 .notchmodule 共享卡片。需要交互或动态数据时，按需复用公开 SDK 和相近示例，只加入与本次目标有关的能力。');
    } else {
      parts.push(manualFeatures(mac));
    }
    if (!edit && !custom && idea.value.trim() === prompts[0]) {
      parts.push('参考 Examples/Pages 的分页和保存做法，保留每页 2、4、6 项，增加 3 项并设为默认。用六行文字核对两页、跨页勾选和重开恢复。');
    }
    parts.push('如需开发原生模块，用对应平台的公开接口独立构建，按实际接口填写清单与最低版本。先 check 并说明数据用途，经我同意后再运行 test 和 dev。交付源码、安装文件、SHA-256 和试用方法。');
    prompt.textContent = parts.join('\n\n');
  }

  function manualFeatures(mac) {
    const parts = ['紧凑指示、通知、设置和尺寸以本次手动选择为准，保留原项目已有能力。'];
    const omitted = [!indicator.checked && '紧凑指示', !notices.checked && '紧凑通知',
      !settings.checked && '独立设置界面', !layout.checked && '尺寸声明'].filter(Boolean);
    if (omitted.length) parts.push('本次不新增' + omitted.join('、') + '。');
    if (indicator.checked) {
      parts.push(mac
        ? '提供 SwiftUI 紧凑指示，平时显示最新状态。空间紧张时优先保留关键信息，兼顾刘海分侧。'
        : '用 ICompactIndicatorHost 设置 CompactIndicator，参考 Examples/Quota。让关键数字稳定显示，试单个和并排布局。');
    }
    if (notices.checked) {
      parts.push('声明 compactNotices，实现 ' + (mac
        ? 'CompactNoticeProviding，通过 CompactNoticeDelivery.post(_:kind:) 按需发送 .progress 或 .result'
        : 'ICompactNoticeProvider，通过 ICompactNoticeDelivery.Post(notice, kind) 按需发送 NoticeKind.Progress 或 NoticeKind.Result') +
        '。进度更新原句柄，结果单独发送。先更新卡片，由底座管理未读、返回摘要与跳转。');
    }
    if (settings.checked) {
      parts.push('提供一个可保存的模块偏好。' + (mac
        ? '实现 ConfigurableModule，借助 HostedModule.connect(to:) 取得宿主，从可见卡片的按钮调用 ModuleSettingsHost.requestSettings()'
        : '实现 IConfigurableModule，从卡片按钮通过启用时的上下文调用 IModuleSettingsHost.RequestSettings()') +
        '。只请求本模块设置，由宿主打开窗口，无需新增能力名。验证重复点击和请求被拒绝。');
    }
    if (layout.checked) {
      const [width, height] = dimensions.map(input => input.value ? String(input.valueAsNumber) : '自动');
      const surfaces = ['卡片'];
      if (indicator.checked) surfaces.push('指示');
      if (notices.checked) surfaces.push('通知', '标题');
      parts.push('声明 moduleLayout，实现 ' + (mac ? 'ModuleLayoutProviding' : 'IModuleLayoutProvider') +
        '。理想内容宽 ' + width + '、高 ' + height + '（' + (mac ? 'pt' : 'DIP') +
        '）。' + (surfaces.length > 1 ? '分别处理' + surfaces.join('、') + '的尺寸。' : '') +
        '按实际分配重排。窄时保留核心操作和关键数值，宽时补充细节。验证三档及 420 窄屏。');
    }
    return parts.join('\n');
  }

  ideas.forEach((button, i) => {
    button.addEventListener('click', () => {
      if (idea.value.trim() && !prompts.includes(idea.value)) draft = idea.value;
      resume.hidden = !draft;
      idea.value = prompts[i];
      render();
    });
  });
  resume.addEventListener('click', () => {
    idea.value = draft;
    draft = '';
    resume.hidden = true;
    render();
    idea.focus({preventScroll:true});
  });
  fields.addEventListener('input', render);
  fields.hidden = sample.hidden = false;
  return os => { mac = os === 'mac'; render(); };
}

// Compare stills of Examples/Transfer. No task or notification runs in the background.
function setupTransfer() {
  const scene = document.querySelector('.transfer-preview');
  const controls = document.querySelector('.transfer-controls');
  const strip = scene.querySelector('.demo-strip');
  const size = controls.querySelector('#show-file-size');
  const [leading, trailing] = strip.querySelectorAll('span');
  const card = scene.querySelector('.demo-card');
  const result = scene.querySelector('.demo-result');
  const steps = {
    start: [68, '↓ 下载中', '68%', '进度只短暂显示，保持静音。'],
    update: [90, '↓ 下载中', '90%', '进度原地更新到 90%，不会在最近通知中留下一条记录。'],
    end: [100, '✓ 下载完成', '182 MB', '下载完成时另发一条结果。面板展开时，结果显示在标题下方。'],
    restore: [100, '100%', '12:40', '顶部恢复下载进度和倒计时。未读圆点提醒你，还能到铃铛里查看下载结果。']
  };
  let tier = 'standard', phase = 'start', mac;
  function render() {
    const width = { standard: mac ? 354 : 356, medium: 480, wide: 560, narrow: 420 }[tier];
    const [percent, left, right, message] = steps[phase];
    for (const button of controls.querySelectorAll('button')) {
      const on = button.dataset.tier === tier || button.dataset.phase === phase;
      button.setAttribute('aria-pressed', String(on));
    }
    const completed = phase === 'end';
    strip.classList.toggle('split', mac && !completed);
    strip.classList.toggle('completed', completed);
    strip.classList.toggle('unread', phase === 'restore');
    leading.textContent = left;
    trailing.hidden = completed && !size.checked;
    trailing.textContent = right;
    card.style.setProperty('--share', 100 * width / 560 + '%');
    card.style.setProperty('--complete', percent + '%');
    card.classList.toggle('wrap-progress', width < 440);
    card.querySelector('b').textContent = percent + '%';
    const speed = card.querySelector('.demo-speed');
    const remaining = card.querySelector('.demo-time');
    speed.hidden = width < 440;
    remaining.hidden = width < 530;
    speed.textContent = percent === 100 ? '已完成' : '2.4 MB/s';
    remaining.textContent = percent === 100 ? '—' : '剩余 ' + Math.ceil(182 * (100-percent) / 240) + ' 秒';
    const detail = width < 440 ? '进度换行' : width < 530 ? '显示速度' : '显示速度和剩余时间';
    result.querySelector('strong').textContent = (tier === 'narrow' ? '模拟窄屏' : '示例内容宽度') +
      ' ' + width + (mac ? ' pt' : ' DIP') + ' · ' + detail;
    result.querySelector('p').textContent = message +
      (completed ? (size.checked ? '提醒附有文件大小 182 MB。' : '提醒只显示「下载完成」。') : '') +
      (mac && phase === 'start' ? '有刘海的 Mac 分两侧显示，无刘海屏幕连成一行。' : '');
  }
  size.addEventListener('change', () => {
    phase = 'end';
    render();
  });
  for (const button of controls.querySelectorAll('button')) {
    button.addEventListener('click', () => {
      tier = button.dataset.tier || tier;
      phase = button.dataset.phase || phase;
      render();
    });
  }
  scene.hidden = controls.hidden = false;
  return os => { mac = os === 'mac'; render(); };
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

// Both rows come from running the film module on the original Tide.png.
// The compressed illustration above the swatches is for display only.
function setupPalette() {
  const panel = document.querySelector('.palette');
  const controls = panel.querySelector('.palette-controls');
  const swatches = [...panel.querySelectorAll('.colors button')];
  const output = panel.querySelector('output');
  const results = {
    5: swatches.map(button => button.dataset.value),
    3: ['#0B4A58', '#869391', '#E6DDC8']
  };
  let count = 5;
  let format = 'hex';
  let selected = 3;

  function value(hex, index) {
    if (format === 'rgb') {
      const channels = hex.match(/[a-f0-9]{2}/gi).map(pair => parseInt(pair, 16));
      return 'rgb(' + channels.join(', ') + ')';
    }
    if (format === 'css') return '--tide-' + (index + 1) + ': ' + hex + ';';
    return hex;
  }

  function preview(index) {
    selected = index;
    const text = swatches[index].dataset.value;
    // Preserve the selection if the browser just offered manual copy.
    if (output.textContent !== text) output.textContent = text;
    swatches.forEach((button, i) => button.classList.toggle('current', i === index));
  }

  function render() {
    const row = results[count];
    for (const pick of controls.querySelectorAll('button')) {
      const on = pick.dataset.count === String(count) || pick.dataset.format === format;
      pick.setAttribute('aria-pressed', String(on));
    }
    swatches.forEach((button, i) => {
      const hex = row[i];
      button.hidden = !hex;
      if (!hex) return;
      button.style.setProperty('--paint', hex);
      button.lastElementChild.textContent = hex;
      button.dataset.value = value(hex, i);
      button.setAttribute('aria-label', '复制 ' + button.dataset.value);
    });
    preview(selected);

    const example = count === 5 ? 3 : 1;
    const label = { hex: 'HEX 色值', rgb: 'RGB 色值', css: 'CSS 变量声明' }[format];
    for (const item of document.querySelectorAll('[data-prompt-count]')) {
      item.textContent = '最多 ' + count + ' 种主色';
    }
    for (const item of document.querySelectorAll('[data-prompt-format]')) {
      item.textContent = ' ' + label + '，例如 ' + value(row[example], example);
    }
    document.querySelector('#palette-mac-1').textContent =
      'private let colorCount = ' + count + '\nprivate let copyFormat: CopyFormat = .' + format;
    document.querySelector('#palette-windows-1').textContent =
      'private const int ColorCount = ' + count + ';\nprivate const CopyFormat Format = CopyFormat.' +
      format[0].toUpperCase() + format.slice(1) + ';';
  }

  for (const pick of controls.querySelectorAll('button')) {
    pick.addEventListener('click', () => {
      if (pick.dataset.count && count !== Number(pick.dataset.count)) {
        count = Number(pick.dataset.count);
        selected = count === 5 ? 3 : 1;
      }
      if (pick.dataset.format) format = pick.dataset.format;
      render();
    });
  }
  swatches.forEach((button, i) => {
    for (const event of ['pointerenter', 'focus', 'click']) {
      button.addEventListener(event, () => preview(i));
    }
  });
  render();
  controls.hidden = false;
  panel.querySelector('.palette-result').hidden = false;
}

setupGuide();
if (document.querySelector('.clock')) setupClock();
if (document.querySelector('.palette')) setupPalette();

(() => {
  'use strict';

  // =========================================================================
  // 1. Themes, Swatches, Harness SVG Marks & Effort Aura
  // =========================================================================

  const THREAD_THEMES = [
    { id: 'claude', label: 'Claude', isLight: false, background: '#262624', raised: '#30302e', code: '#1f1e1d', border: '#3e3e38', text: '#e8e6dc', muted: '#a6a39a', accent: '#d97757', added: '#7fa86a', removed: '#c46a5b', fault: '#e0705f' },
    { id: 'terminal', label: 'Match terminal', isLight: false, background: '#0d1117', raised: '#1e2228', code: '#0a0d12', border: '#282c32', text: '#d6dbe5', muted: '#8b93a7', accent: '#60a5fa', added: '#449dab', removed: '#b4545f', fault: '#f7768e' },
    { id: 'tokyo-night', label: 'Tokyo Night', isLight: false, background: '#1a1b26', raised: '#24283b', code: '#16161e', border: '#292e42', text: '#c0caf5', muted: '#737aa2', accent: '#7aa2f7', added: '#449dab', removed: '#914c54', fault: '#f7768e' },
    { id: 'codex', label: 'Codex', isLight: false, background: '#181818', raised: '#2a2a2a', code: '#111111', border: '#303030', text: '#ececec', muted: '#8f8f8f', accent: '#339cff', added: '#3fb950', removed: '#f85149', fault: '#ff6b6b' },
    { id: 'graphite', label: 'Graphite', isLight: false, background: '#1e1f22', raised: '#2b2d31', code: '#17181a', border: '#35373c', text: '#dcdee3', muted: '#8b8f98', accent: '#5e9cff', added: '#4fb57a', removed: '#d0605e', fault: '#ef6b73' },
    { id: 'black', label: 'Black', isLight: false, background: '#000000', raised: '#161616', code: '#0b0b0b', border: '#262626', text: '#e6e6e6', muted: '#8a8a8a', accent: '#7aa2f7', added: '#4fb57a', removed: '#d0605e', fault: '#ef6b73' },
    { id: 'claude-light', label: 'Claude light', isLight: true, background: '#faf9f5', raised: '#efede4', code: '#f1efe7', border: '#e2dfd4', text: '#29261b', muted: '#66635a', accent: '#ad4f2c', added: '#2e7d32', removed: '#b3412f', fault: '#b3261e' },
    { id: 'codex-light', label: 'Codex light', isLight: true, background: '#ffffff', raised: '#f2f2f2', code: '#f7f7f7', border: '#e5e5e5', text: '#0d0d0d', muted: '#6e6e6e', accent: '#0169cc', added: '#1a7f37', removed: '#cf222e', fault: '#c62828' },
  ];

  const WINDOW_THEMES = [
    { id: 'lapis', label: 'Command', isLight: false, chromeRadius: 2, window: '#080a0e', panel: '#0a0d12', stage: '#0d1117', card: '#121721', elevated: '#171e2b', hover: '#1a2232', selected: '#1b2538', border: '#1f2937', borderBright: '#2e3b50', text: '#edf2f7', muted: '#8e9eb3', subtle: '#58657a', accent: '#60a5fa', activity: '#60a5fa', attention: '#e59b4b', fault: '#ff6b5a', added: '#6ee7b7', removed: '#f87171' },
    { id: 'graphite', label: 'Graphite', isLight: false, chromeRadius: 4, window: '#18191c', panel: '#17181a', stage: '#1e1f22', card: '#26282c', elevated: '#2b2d31', hover: '#2f3136', selected: '#35373c', border: '#35373c', borderBright: '#464950', text: '#dcdee3', muted: '#8b8f98', subtle: '#5f646d', accent: '#5e9cff', activity: '#5e9cff', attention: '#e5b063', fault: '#ef6b73', added: '#4fb57a', removed: '#d0605e' },
    { id: 'daylight', label: 'Daylight', isLight: true, chromeRadius: 6, window: '#f3f2ee', panel: '#efede6', stage: '#faf9f5', card: '#ffffff', elevated: '#f5f4ef', hover: '#ebe9e1', selected: '#e3e0d6', border: '#dfddd3', borderBright: '#c9c6b9', text: '#1f2328', muted: '#5f656e', subtle: '#8c929b', accent: '#2563eb', activity: '#2563eb', attention: '#b45309', fault: '#c62828', added: '#1a7f37', removed: '#cf222e' },
    { id: 'solarized', label: 'Solarized', isLight: false, chromeRadius: 2, window: '#00212b', panel: '#002631', stage: '#002b36', card: '#073642', elevated: '#0b3d4a', hover: '#0d4452', selected: '#114b5a', border: '#134c5b', borderBright: '#236171', text: '#eee8d5', muted: '#93a1a1', subtle: '#657b83', accent: '#268bd2', activity: '#2aa198', attention: '#b58900', fault: '#dc322f', added: '#859900', removed: '#cb4b16' },
    { id: 'amber', label: 'Amber', isLight: false, chromeRadius: 0, window: '#090806', panel: '#0d0b09', stage: '#12100d', card: '#181511', elevated: '#201c16', hover: '#252019', selected: '#2b241b', border: '#2d261d', borderBright: '#423729', text: '#f2eadc', muted: '#a69882', subtle: '#6e6352', accent: '#e59b4b', activity: '#e5b063', attention: '#e59b4b', fault: '#e0705f', added: '#7fa86a', removed: '#c46a5b' },
    { id: 'contrast', label: 'Contrast', isLight: false, chromeRadius: 0, window: '#000000', panel: '#050505', stage: '#0a0a0a', card: '#121212', elevated: '#1a1a1a', hover: '#1f1f1f', selected: '#262626', border: '#3a3a3a', borderBright: '#5a5a5a', text: '#ffffff', muted: '#b8b8b8', subtle: '#7a7a7a', accent: '#7aa2f7', activity: '#5ec2e8', attention: '#f0b949', fault: '#ff6b6b', added: '#4fb57a', removed: '#f85149' },
    { id: 'oled', label: 'OLED', isLight: false, chromeRadius: 2, window: '#000000', panel: '#000000', stage: '#000000', card: '#0b0b0b', elevated: '#141414', hover: '#171717', selected: '#1d1d1d', border: '#1d1d1d', borderBright: '#2e2e2e', text: '#e6e6e6', muted: '#8a8a8a', subtle: '#555555', accent: '#7aa2f7', activity: '#60a5fa', attention: '#e59b4b', fault: '#ef6b73', added: '#4fb57a', removed: '#d0605e' },
    { id: 'rust', label: 'Rust', isLight: false, chromeRadius: 2, window: '#120b0c', panel: '#150d0f', stage: '#110a0b', card: '#1b1214', elevated: '#231618', hover: '#291a1d', selected: '#331f23', border: '#382226', borderBright: '#543137', text: '#f3e8ea', muted: '#b08f94', subtle: '#785b60', accent: '#e05a47', activity: '#f07b67', attention: '#e59b4b', fault: '#ff6b6b', added: '#6ec48c', removed: '#f06060' },
  ];

  const CATEGORY_SWATCHES = [
    { id: 'blue', label: 'Blue', darkHex: '#6fa6ff', lightHex: '#2360c4' },
    { id: 'green', label: 'Green', darkHex: '#71cf8a', lightHex: '#1f7340' },
    { id: 'purple', label: 'Purple', darkHex: '#b69cff', lightHex: '#7347c9' },
    { id: 'yellow', label: 'Yellow', darkHex: '#e6c36a', lightHex: '#875a00' },
    { id: 'cyan', label: 'Cyan', darkHex: '#56d0e0', lightHex: '#056f82' },
    { id: 'pink', label: 'Pink', darkHex: '#f29ac6', lightHex: '#b03374' },
    { id: 'red', label: 'Red', darkHex: '#f2777e', lightHex: '#bb2f39' },
    { id: 'grey', label: 'Grey', darkHex: '#9ba5b2', lightHex: '#5f6774' },
  ];

  const HARNESS_GLYPHS = {
    codex: {
      vb: '0 0 20 20',
      d: 'M11.248 18.25q-.825 0-1.568-.314a4.3 4.3 0 0 1-1.32-.874 4 4 0 0 1-1.304.214 4 4 0 0 1-2.046-.544 4.27 4.27 0 0 1-1.518-1.485 4 4 0 0 1-.56-2.095q0-.48.131-1.04A4.4 4.4 0 0 1 2.04 10.71a4.07 4.07 0 0 1 .017-3.4 4.2 4.2 0 0 1 1.056-1.418 3.8 3.8 0 0 1 1.6-.842 3.9 3.9 0 0 1 .76-1.683q.593-.759 1.451-1.188a4.04 4.04 0 0 1 1.832-.429q.825 0 1.567.313.742.314 1.32.875a4 4 0 0 1 1.304-.215q1.106 0 2.046.545a4.14 4.14 0 0 1 1.501 1.485q.578.941.578 2.095 0 .48-.132 1.04.66.61 1.023 1.419.363.792.363 1.666 0 .892-.38 1.717a4.3 4.3 0 0 1-1.072 1.435 3.8 3.8 0 0 1-1.584.825 3.8 3.8 0 0 1-.775 1.683 4.06 4.06 0 0 1-1.436 1.188 4.04 4.04 0 0 1-1.832.429m-4.076-2.062q.825 0 1.435-.347l3.103-1.782a.36.36 0 0 0 .164-.313v-1.42L7.881 14.62a.67.67 0 0 1-.726 0l-3.118-1.798a.5.5 0 0 1-.017.115v.198q0 .841.396 1.551.413.693 1.139 1.089a3.2 3.2 0 0 0 1.617.412m.165-2.69a.4.4 0 0 0 .181.05q.083 0 .165-.05l1.238-.71-3.977-2.31a.7.7 0 0 1-.363-.643v-3.58q-.825.362-1.32 1.122a2.9 2.9 0 0 0-.495 1.65q0 .809.413 1.55.412.743 1.072 1.123zm3.91 3.663q.875 0 1.585-.396a2.96 2.96 0 0 0 1.534-2.64v-3.564a.32.32 0 0 0-.165-.297l-1.254-.726v4.604a.7.7 0 0 1-.363.643l-3.119 1.799a3 3 0 0 0 1.783.577m.627-6.039V8.878L10.01 7.822 8.129 8.878v2.244l1.881 1.056zM7.057 5.859a.7.7 0 0 1 .363-.644l3.119-1.798a3 3 0 0 0-1.782-.578q-.874 0-1.584.396A2.96 2.96 0 0 0 6.05 4.324a3.07 3.07 0 0 0-.396 1.551v3.547q0 .199.165.314l1.237.726zm8.383 7.887q.825-.364 1.303-1.123.495-.758.495-1.65a3.15 3.15 0 0 0-.412-1.55q-.413-.743-1.073-1.123l-3.086-1.782q-.099-.065-.181-.049a.3.3 0 0 0-.165.05l-1.238.692 3.993 2.327a.6.6 0 0 1 .264.264.64.64 0 0 1 .1.363zm-3.317-8.382a.63.63 0 0 1 .726 0l3.135 1.831v-.297q0-.792-.396-1.501a2.86 2.86 0 0 0-1.105-1.155q-.71-.43-1.65-.43-.825 0-1.436.347L8.294 5.941a.36.36 0 0 0-.165.314v1.418z',
    },
    claude: {
      vb: '0 0 24 24',
      d: 'm4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z',
    },
    omp: { vb: '0 0 64 64', d: 'M14 16h36v8H40v32h-8V24h-6v22h-8V24h-4z' },
    grok: {
      vb: '56 56 400 400',
      d: 'M210.484 312.759L343.465 210.383C349.984 205.364 359.302 207.322 362.408 215.117C378.758 256.231 371.454 305.64 338.925 339.563C306.397 373.487 261.137 380.927 219.768 363.983L174.577 385.803C239.394 432.008 318.104 420.581 367.289 369.251C406.303 328.564 418.386 273.104 407.088 223.091L407.19 223.198C390.807 149.726 411.218 120.359 453.03 60.3072C454.02 58.8833 455.01 57.4595 456 56L400.978 113.382V113.204L210.45 312.794 M183.042 337.641C136.519 291.294 144.54 219.567 184.236 178.203C213.59 147.59 261.683 135.096 303.666 153.464L348.755 131.75C340.632 125.627 330.221 119.042 318.275 114.414C264.277 91.2407 199.63 102.774 155.735 148.516C113.513 192.549 100.236 260.254 123.036 318.027C140.069 361.206 112.148 391.748 84.0229 422.575C74.0561 433.503 64.0553 444.431 56 456L183.007 337.677',
    },
    kimi: {
      vb: '-0.5 0 25 25',
      d: 'M21.7202 0.939941C22.9502 0.939941 23.9502 1.93994 23.9502 3.16994C23.9502 4.39994 22.9502 5.39994 21.7202 5.39994H19.7502C19.6002 5.39994 19.4902 5.27994 19.4902 5.13994V3.16994C19.4902 1.93994 20.4902 0.939941 21.7202 0.939941Z M9.39 13.9501L17.82 5.59012C17.98 5.43012 17.89 5.12012 17.68 5.12012H13.14C13.14 5.12012 13.04 5.14012 13 5.18012L3.92 14.1901C3.78 14.3301 3.57 14.2101 3.57 13.9801V5.39012C3.57 5.24012 3.47 5.12012 3.35 5.12012H0.219999C0.0999993 5.12012 0 5.24012 0 5.39012V23.9201C0 24.0701 0.0999993 24.1901 0.219999 24.1901H3.35C3.47 24.1901 3.57 24.0701 3.57 23.9201V20.1401C3.57 20.0601 3.6 19.9801 3.65 19.9301L6.47 17.1401C6.54 17.0701 6.63 17.0601 6.71 17.1101L14.24 22.6501C15.47 23.4801 16.85 23.9901 18.25 24.1401C18.37 24.1501 18.48 24.0301 18.48 23.8701V20.3101C18.48 20.1701 18.4 20.0601 18.29 20.0501C17.47 19.9201 16.66 19.6001 15.94 19.1101L9.42 14.3901C9.28 14.3001 9.27 14.0701 9.39 13.9501Z',
    },
    opencode: { vb: '-30 0 300 300', d: 'M180 240H60V120H180V240Z M180 60H60V240H180V60ZM240 300H0V0H240V300Z' },
    agy: {
      vb: '0 0 100 100',
      d: 'M85.2843 88.0301C90.1329 91.6664 97.4057 89.2422 90.7389 82.5755C70.7389 63.1816 74.9813 9.84827 50.1329 9.84827C25.2843 9.84827 29.5267 63.1816 9.52673 82.5755C2.25402 89.8483 10.1328 91.6664 14.9813 88.0301C33.7692 75.3028 32.5571 52.8786 50.1329 52.8786C67.7086 52.8786 66.4965 75.3028 85.2843 88.0301Z',
    },
  };

  const CANONICAL_HARNESSES = [
    { id: 'agy', label: 'Antigravity' },
    { id: 'claude', label: 'Claude' },
    { id: 'codex', label: 'Codex' },
    { id: 'omp', label: 'OMP' },
    { id: 'opencode', label: 'OpenCode' },
    { id: 'grok', label: 'Grok' },
    { id: 'kimi', label: 'Kimi' },
    { id: 'shell', label: 'Shell' },
  ];

  const FALLBACK_CATALOG = [
    { id: 'agy', label: 'Antigravity', models: [
      { id: 'gemini-4-neon-high', label: 'Gemini 4 Neon', efforts: ['low', 'medium', 'high', 'xhigh'], defaultEffort: 'high' },
      { id: 'gemini-4-carbon-high', label: 'Gemini 4 Carbon', efforts: ['low', 'medium', 'high'], defaultEffort: 'high' },
      { id: 'gemini-4-hydrogen-medium', label: 'Gemini 4 Hydrogen', efforts: ['low', 'medium', 'high'], defaultEffort: 'medium' },
    ]},
    { id: 'claude', label: 'Claude', models: [
      { id: 'claude-fable-5-2', label: 'Fable 5.2', efforts: ['low', 'medium', 'high', 'xhigh', 'max'], defaultEffort: 'high' },
      { id: 'claude-opus-5-5', label: 'Opus 5.5', efforts: ['low', 'medium', 'high', 'xhigh', 'max'], defaultEffort: 'high' },
      { id: 'claude-sonnet-5-5', label: 'Sonnet 5.5', efforts: ['low', 'medium', 'high'], defaultEffort: 'medium' },
      { id: 'claude-haiku-4-5', label: 'Haiku 4.5', efforts: ['low', 'medium'], defaultEffort: 'low' },
    ]},
    { id: 'codex', label: 'Codex', models: [
      { id: 'gpt-6.2-astra', label: 'GPT-6.2 Astra', efforts: ['low', 'medium', 'high', 'xhigh'], defaultEffort: 'high' },
      { id: 'gpt-6.2-sol', label: 'GPT-6.2 Sol', efforts: ['low', 'medium', 'high'], defaultEffort: 'high' },
    ]},
    { id: 'omp', label: 'OMP', models: [{ id: 'deepseek-v4.1-flash', label: 'DeepSeek V4.1 Flash', efforts: ['low', 'medium', 'high'], defaultEffort: 'high' }] },
    { id: 'opencode', label: 'OpenCode', models: [{ id: 'anthropic/claude-opus-4-5', label: 'Opus 4.5', efforts: ['low', 'medium', 'high'], defaultEffort: 'high' }] },
    { id: 'grok', label: 'Grok', models: [{ id: 'grok-4', label: 'Grok 4', efforts: ['low', 'medium', 'high'], defaultEffort: 'high' }] },
    { id: 'kimi', label: 'Kimi', models: [{ id: 'kimi-k2.5', label: 'Kimi K2.5', efforts: ['low', 'medium', 'high', 'xhigh'], defaultEffort: 'high' }] },
  ];

  const FALLBACK_SLASH = [
    { name: '/model', description: 'Switch active model', source: 'builtin' },
    { name: '/effort', description: 'Set thinking depth (low, medium, high, xhigh, max)', source: 'builtin' },
    { name: '/compact', description: 'Compact context window', source: 'builtin' },
    { name: '/clear', description: 'Clear current conversation', source: 'builtin' },
    { name: '/status', description: 'Show session status & context', source: 'builtin' },
  ];

  const MEDIA_EXTS = {
    image: new Set(['png', 'jpg', 'jpeg', 'webp', 'gif', 'svg']),
    audio: new Set(['mp3', 'wav', 'm4a', 'aac', 'ogg']),
    video: new Set(['mp4', 'mov', 'webm']),
  };

  // =========================================================================
  // 2. Application State
  // =========================================================================

  const urlParams = new URLSearchParams(window.location.search);
  let gatewayToken = urlParams.get('token') || localStorage.getItem('lapis_gateway_token') || '';
  if (urlParams.get('token')) {
    localStorage.setItem('lapis_gateway_token', gatewayToken);
  }

  const state = {
    config: {
      windowTheme: 'lapis',
      visualTheme: 'claude',
      darkVisualTheme: 'claude',
      lightVisualTheme: 'claude-light',
      appearance: 'dark',
      density: 'comfortable',
      sidebarVisible: true,
      sidebarWidth: 252,
      previewsVisible: false,
      readingFont: 'Avenir Next',
      codeFont: 'system',
      readingSize: 16,
      readingWidth: 64,
      visualAll: true,
      terminalFontFamily: 'SF Mono',
      terminalFontSize: 14,
      scrollToBottomOnTyping: true,
      editor: 'Visual Studio Code',
      alertSound: false,
      finishSound: false,
      notify: false,
      keepAwake: true,
      guessNextPrompt: true,
      defaultHarness: 'agy',
      defaultMode: 'full',
      defaultFolder: '',
      overdueHours: 12,
      configPath: '',
      categoryColors: {},
    },
    isLight: false,
    sessions: [],
    categories: [],
    closedCount: 0,
    selectedSessionId: null,
    selectedAgentIds: new Set(),
    lastClickedAgentId: null,
    harnesses: [],
    sshHosts: [],
    slashCommands: [],
    hotFolders: [],

    // Thread state
    transcriptCache: new Map(), // id -> response
    lastThreadSig: '',
    expandedWorkBlocks: new Set(),
    expandedSteps: new Set(),
    expandedPeerTurns: new Set(),
    expandedLiveWork: false,
    expandedRunningTasks: false,
    expandedTaskIds: new Set(),
    isNearBottom: true,
    queuedPrompts: new Map(), // id -> string[]
    promptHistory: new Map(), // id -> string[]
    historyCursor: null,
    stashedDraft: '',
    attachments: [],
    filledOfferText: null,
    completionItems: [],
    completionIndex: 0,
    completionDismissed: false,

    // Terminal state
    termRevision: 0,
    termFrame: null,
    termCellW: 8.4,
    termCellH: 18,
    termLastGrid: { cols: 0, rows: 0 },
    termFindOpen: false,
    termFindQuery: '',
    termFindMatches: [],
    termFindIdx: 0,
    termFocused: false,
    termBlinkOn: true,
    termScrollAcc: 0,

    // Modal state
    activeModal: null,
    authModalOpen: false,
    dismissedErrors: new Set(),
    daemonPid: null,
  };

  // =========================================================================
  // 3. Utilities & Color / SVG Helpers
  // =========================================================================

  function escHtml(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function parseHex(hex) {
    let h = String(hex || '').trim().replace(/^#/, '');
    if (h.length === 3) h = h.split('').map(c => c + c).join('');
    if (h.length !== 6) return null;
    const n = parseInt(h, 16);
    if (Number.isNaN(n)) return null;
    return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255 };
  }

  function mixHex(hexA, hexB, t) {
    const a = parseHex(hexA);
    const b = parseHex(hexB);
    if (!a || !b) return hexA;
    const f = Math.max(0, Math.min(1, t));
    const r = Math.round(a.r * (1 - f) + b.r * f);
    const g = Math.round(a.g * (1 - f) + b.g * f);
    const bl = Math.round(a.b * (1 - f) + b.b * f);
    return '#' + [r, g, bl].map(v => v.toString(16).padStart(2, '0')).join('');
  }

  function intRgbToCss(val, fallback = '#e5e7eb') {
    if (typeof val !== 'number' || Number.isNaN(val)) return fallback;
    const hex = (val & 0xffffff).toString(16).padStart(6, '0');
    return `#${hex}`;
  }

  function resolvedCategoryHex(rawHex) {
    const lower = String(rawHex || '').trim().toLowerCase();
    const swatch = CATEGORY_SWATCHES.find(
      s => s.darkHex.toLowerCase() === lower || s.lightHex.toLowerCase() === lower || s.id === lower
    );
    return swatch ? (state.isLight ? swatch.lightHex : swatch.darkHex) : (rawHex || '#6fa6ff');
  }

  function harnessMarkSvg(harness, size = 14) {
    const key = String(harness || '').trim().toLowerCase();
    const spec = HARNESS_GLYPHS[key];
    if (spec) {
      return `<svg viewBox="${spec.vb}" width="${size}" height="${size}" fill="currentColor" fill-rule="evenodd" aria-hidden="true"><path d="${spec.d}"/></svg>`;
    }
    if (!key || ['shell', 'zsh', 'bash', 'fish', 'terminal'].includes(key)) {
      return `<svg viewBox="0 0 16 16" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 4.3L7.5 8 3 11.7M8.3 11.7h5.1"/></svg>`;
    }
    const abbr = escHtml(key.slice(0, 2).toUpperCase());
    return `<span style="font-family:var(--code-font);font-size:${Math.max(8, Math.round(size * 0.56))}px;font-weight:700;">${abbr}</span>`;
  }

  function displayModelName(rawModel) {
    const trimmed = String(rawModel || '').trim();
    if (!trimmed) return '';
    let base = trimmed;
    let baseLower = trimmed.toLowerCase();
    for (const suffix of ['-xhigh', '-high', '-medium', '-low', '-max']) {
      if (baseLower.endsWith(suffix)) {
        base = base.slice(0, -suffix.length);
        baseLower = baseLower.slice(0, -suffix.length);
        break;
      }
    }
    if (baseLower.includes('neon')) return 'Neon';
    if (baseLower.includes('hydrogen')) return 'Hydrogen';
    if (baseLower.includes('astra')) return 'Astra';
    if (baseLower.includes('opus-5-5') || baseLower.includes('opus-5.5')) return 'Opus 5.5';
    if (baseLower.includes('sonnet-5-5') || baseLower.includes('sonnet-5.5')) return 'Sonnet 5.5';
    if (baseLower.includes('fable-5-2') || baseLower.includes('fable-5.2')) return 'Fable 5.2';
    if (baseLower.startsWith('claude-')) {
      return base.slice(7).replace(/-/g, ' ').replace(/\b\w/g, c => c.toUpperCase());
    }
    return base;
  }

  function normalizeEffort(effort) {
    const e = String(effort || '').trim().toLowerCase().replace(/[\s_-]+/g, '');
    if (e === 'minimal' || e === 'low') return 'low';
    if (e === 'medium') return 'medium';
    if (e === 'high') return 'high';
    if (e === 'xhigh' || e === 'extrahigh') return 'xhigh';
    if (e === 'max') return 'max';
    return '';
  }

  function effortClass(effort) {
    const n = normalizeEffort(effort);
    return n ? `effort-${n}` : '';
  }

  function displayTitleForSession(session) {
    const base = baseDisplayTitle(session);
    const peers = state.sessions.filter(s => s.category === session.category);
    const matching = peers.filter(s => baseDisplayTitle(s) === base);
    if (matching.length <= 1) return base;
    const idx = matching.findIndex(s => s.id === session.id);
    return idx <= 0 ? base : `${base} · ${idx + 1}`;
  }

  function baseDisplayTitle(session) {
    const t = String(session.title || '').trim();
    if (t) return t;
    const cwd = String(session.cwd || '').trim();
    if (!cwd || cwd === '~') return '~';
    const parts = cwd.split('/').filter(Boolean);
    return parts.length ? parts[parts.length - 1] : '/';
  }

  function shortenPath(p) {
    const s = String(p || '').trim();
    if (!s) return '~';
    return s.replace(/^\/Users\/[^/]+/, '~').replace(/^\/home\/[^/]+/, '~');
  }

  function formatDurationMs(ms) {
    if (!ms || ms < 0) return '0s';
    if (ms < 1000) return `${ms}ms`;
    return formatDurationSec(Math.floor(ms / 1000));
  }

  function formatDurationSec(sec) {
    const s = Math.max(0, Math.floor(sec));
    if (s < 60) return `${s}s`;
    const m = Math.floor(s / 60);
    const rem = s % 60;
    if (m < 60) return rem === 0 ? `${m}m` : `${m}m ${rem}s`;
    const h = Math.floor(m / 60);
    const rm = m % 60;
    return rm === 0 ? `${h}h` : `${h}h ${rm}m`;
  }

  function formatCompactTokens(v) {
    const n = Number(v || 0);
    if (n >= 1_000_000_000) return `${(n / 1_000_000_000).toFixed(1)}B`;
    if (n >= 1_000_000) return n % 1_000_000 === 0 ? `${n / 1_000_000}M` : `${(n / 1_000_000).toFixed(1)}M`;
    if (n >= 1_000) return `${Math.round(n / 1_000)}k`;
    return String(n);
  }

  function relativeTime(ms) {
    if (!ms) return '';
    const diff = Math.max(0, Math.floor((Date.now() - ms) / 1000));
    if (diff < 60) return `${Math.max(1, diff)}s ago`;
    const m = Math.floor(diff / 60);
    if (m < 60) return `${m}m ago`;
    const h = Math.floor(m / 60);
    if (h < 24) return `${h}h ago`;
    const d = Math.floor(h / 24);
    return d < 30 ? `${d}d ago` : `${Math.floor(d / 30)}mo ago`;
  }

  function isSessionWorking(session) {
    if (!session) return false;
    const st = String(session.status || '').trim().toLowerCase();
    return ['working', 'running', 'busy', 'thinking', 'streaming'].includes(st);
  }

  function mediaUrl(path) {
    let url = `/api/media?path=${encodeURIComponent(path)}`;
    if (gatewayToken) url += `&token=${encodeURIComponent(gatewayToken)}`;
    return url;
  }

  function fileExtension(path) {
    const clean = String(path || '').split('?')[0].split('#')[0];
    const dot = clean.lastIndexOf('.');
    return dot >= 0 ? clean.slice(dot + 1).toLowerCase() : '';
  }

  function toast(msg, isError = false) {
    const host = document.getElementById('toast-host');
    const el = document.createElement('div');
    el.className = 'toast-pill' + (isError ? ' is-error' : '');
    el.textContent = msg;
    host.appendChild(el);
    setTimeout(() => el.remove(), isError ? 4200 : 2400);
  }

  function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      return navigator.clipboard.writeText(text).catch(() => fallbackCopy(text));
    }
    fallbackCopy(text);
    return Promise.resolve();
  }

  function fallbackCopy(text) {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    try { document.execCommand('copy'); } catch (_) {}
    ta.remove();
  }

  // =========================================================================
  // 4. HTTP + RPC Client
  // =========================================================================

  async function apiFetch(path, options = {}) {
    const headers = Object.assign({}, options.headers || {});
    if (gatewayToken) {
      headers['Authorization'] = `Bearer ${gatewayToken}`;
    }
    const res = await fetch(path, Object.assign({}, options, { headers }));
    if (res.status === 401) {
      if (!state.authModalOpen) {
        openTokenPromptModal();
      }
      throw new Error('Unauthorized (gateway token required)');
    }
    const data = await res.json();
    if (!res.ok || (data && data.kind === 'error') || (data && data.error)) {
      throw new Error((data && (data.error || data.message)) || `HTTP ${res.status}`);
    }
    return data;
  }

  function apiGet(path) {
    return apiFetch(path, { method: 'GET' });
  }

  function apiPost(path, body) {
    return apiFetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  }

  function rpc(opObj) {
    return apiPost('/api/rpc', opObj);
  }

  async function uploadAttachmentFile(file) {
    const name = encodeURIComponent(file && file.name ? file.name : 'attachment.png');
    const data = await apiFetch(`/api/upload?name=${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/octet-stream' },
      body: file,
    });
    return data.path;
  }

  async function addAttachedFiles(fileList) {
    for (const f of fileList) {
      if (!f) continue;
      try {
        const remotePath = await uploadAttachmentFile(f);
        if (remotePath) state.attachments.push(`@${remotePath}`);
      } catch (err) {
        toast(`Upload failed (${f.name || 'file'}): ${err.message}`, true);
      }
    }
    renderComposer();
  }

  // =========================================================================
  // 5. Theme Engine
  // =========================================================================

  function resolveReadingFontCss(spec) {
    const s = String(spec || '').trim().toLowerCase();
    if (!s || s === 'system' || s === 'sans' || s === 'default') {
      return `'Avenir Next', -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif`;
    }
    if (s === 'serif' || s === 'editorial') return `Georgia, 'Iowan Old Style', serif`;
    if (s === 'rounded') return `'SF Pro Rounded', 'Nunito', 'Avenir Next', sans-serif`;
    if (s === 'mono' || s === 'monospaced' || s === 'monospace') return `var(--code-font)`;
    return `'${spec.replace(/'/g, '')}', 'Avenir Next', sans-serif`;
  }

  function resolveCodeFontCss(spec) {
    const s = String(spec || '').trim().toLowerCase();
    if (!s || s === 'system' || s === 'mono' || s === 'sf mono') {
      return `'SF Mono', 'JetBrains Mono', ui-monospace, 'Cascadia Code', Menlo, Consolas, monospace`;
    }
    return `'${spec.replace(/'/g, '')}', ui-monospace, Menlo, monospace`;
  }

  function applyTheme(cfg) {
    const appearance = String(cfg.appearance || 'dark').toLowerCase();
    const systemLight = window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches;
    const isLight = appearance === 'light' || (appearance === 'system' && systemLight);

    const winTheme = WINDOW_THEMES.find(w => w.id === String(cfg.windowTheme || '').toLowerCase())
      || WINDOW_THEMES.find(w => w.id === (isLight ? 'daylight' : 'amber'))
      || WINDOW_THEMES[0];

    let visualId = String(cfg.visualTheme || 'claude').toLowerCase();
    if (appearance === 'system') {
      visualId = isLight ? String(cfg.lightVisualTheme || 'claude-light').toLowerCase() : String(cfg.darkVisualTheme || 'claude').toLowerCase();
    } else if (visualId !== 'terminal') {
      const match = THREAD_THEMES.find(t => t.id === visualId);
      if (!match || match.isLight !== isLight) {
        visualId = isLight ? String(cfg.lightVisualTheme || 'claude-light').toLowerCase() : String(cfg.darkVisualTheme || 'claude').toLowerCase();
      }
    }

    const isTerminal = visualId === 'terminal';
    const thread = isTerminal
      ? {
          id: 'terminal',
          isLight: winTheme.isLight,
          background: winTheme.stage,
          raised: winTheme.isLight ? mixHex(winTheme.stage, '#000000', 0.05) : mixHex(winTheme.stage, '#ffffff', 0.08),
          code: winTheme.isLight ? mixHex(winTheme.stage, '#000000', 0.04) : mixHex(winTheme.stage, '#000000', 0.22),
          border: winTheme.isLight ? mixHex(winTheme.stage, '#000000', 0.12) : mixHex(winTheme.stage, '#ffffff', 0.12),
          text: winTheme.isLight ? winTheme.text : '#d6dbe5',
          muted: winTheme.isLight ? winTheme.muted : '#8b93a7',
          accent: winTheme.accent,
          added: '#449dab',
          removed: '#b4545f',
          fault: '#f7768e',
        }
      : (THREAD_THEMES.find(t => t.id === visualId) || THREAD_THEMES[0]);

    state.isLight = isTerminal ? winTheme.isLight : thread.isLight;

    const root = document.documentElement.style;
    if (isTerminal) {
      root.setProperty('--window-bg', winTheme.window);
      root.setProperty('--sidebar-bg', winTheme.panel);
      root.setProperty('--stage-bg', winTheme.stage);
      root.setProperty('--card-bg', winTheme.card);
      root.setProperty('--card-elevated', winTheme.elevated);
      root.setProperty('--code-bg', thread.code);
      root.setProperty('--hover-bg', winTheme.hover);
      root.setProperty('--selected-bg', winTheme.selected);
      root.setProperty('--hairline', winTheme.border);
      root.setProperty('--hairline-bright', winTheme.borderBright);
      root.setProperty('--text-primary', winTheme.text);
      root.setProperty('--text-secondary', winTheme.muted);
      root.setProperty('--text-tertiary', winTheme.subtle);
      root.setProperty('--accent', winTheme.accent);
      root.setProperty('--added', winTheme.added);
      root.setProperty('--removed', winTheme.removed);
      root.setProperty('--fault', winTheme.fault);
      root.setProperty('--activity', winTheme.activity);
      root.setProperty('--attention', winTheme.attention);
    } else {
      const hoverHex = thread.isLight ? mixHex(thread.background, '#000000', 0.045) : mixHex(thread.background, '#ffffff', 0.055);
      const borderBright = thread.isLight ? mixHex(thread.border, '#000000', 0.14) : mixHex(thread.border, '#ffffff', 0.12);
      const tertiary = mixHex(thread.muted, thread.background, 0.36);
      root.setProperty('--window-bg', thread.code);
      root.setProperty('--sidebar-bg', thread.code);
      root.setProperty('--stage-bg', thread.background);
      root.setProperty('--card-bg', thread.raised);
      root.setProperty('--card-elevated', thread.raised);
      root.setProperty('--code-bg', thread.code);
      root.setProperty('--hover-bg', hoverHex);
      root.setProperty('--selected-bg', thread.raised);
      root.setProperty('--hairline', thread.border);
      root.setProperty('--hairline-bright', borderBright);
      root.setProperty('--text-primary', thread.text);
      root.setProperty('--text-secondary', thread.muted);
      root.setProperty('--text-tertiary', tertiary);
      root.setProperty('--accent', thread.accent);
      root.setProperty('--added', thread.added);
      root.setProperty('--removed', thread.removed);
      root.setProperty('--fault', thread.fault);
      root.setProperty('--activity', thread.accent);
      root.setProperty('--attention', thread.isLight ? '#b45309' : '#e59b4b');
    }

    root.setProperty('--composer-fill', state.isLight ? 'var(--card-bg)' : 'var(--code-bg)');
    root.setProperty('--effort-low-ink', state.isLight ? '#5c6678' : '#8b93a6');
    root.setProperty('--effort-med-ink', state.isLight ? '#256399' : '#6ea6d6');
    root.setProperty('--effort-high-ink', state.isLight ? '#9c6312' : '#e5b063');
    root.setProperty('--effort-xhigh-ink', state.isLight ? '#b54720' : '#e8865e');
    root.setProperty('--effort-max-ink', state.isLight ? '#7e34a8' : '#cf8aeb');

    const density = String(cfg.density || 'comfortable').toLowerCase();
    const rowH = density === 'compact' ? 28 : density === 'minimal' ? 26 : 30;
    root.setProperty('--sidebar-row-height', `${rowH}px`);

    const sbWidth = Math.max(180, Math.min(440, Number(cfg.sidebarWidth) || 252));
    root.setProperty('--sidebar-width', `${sbWidth}px`);
    document.getElementById('sidebar').classList.toggle('collapsed', cfg.sidebarVisible === false);
    document.getElementById('preview-strip').hidden = !cfg.previewsVisible;

    const rSize = Math.max(11, Math.min(24, Number(cfg.readingSize) || 16));
    const rWidth = Math.max(45, Math.min(100, Number(cfg.readingWidth) || 64));
    const tSize = Math.max(10, Math.min(28, Number(cfg.terminalFontSize) || 14));
    root.setProperty('--reading-font', resolveReadingFontCss(cfg.readingFont));
    root.setProperty('--code-font', resolveCodeFontCss(cfg.codeFont));
    root.setProperty('--reading-size', `${rSize}px`);
    root.setProperty('--reading-width-pct', String(rWidth));
    root.setProperty('--term-font', resolveCodeFontCss(cfg.terminalFontFamily));
    root.setProperty('--term-size', `${tSize}px`);
    measureTerminalCell();
  }

  async function saveConfig(mutator) {
    const next = Object.assign({}, state.config);
    mutator(next);
    state.config = next;
    applyTheme(next);
    try {
      const resp = await apiPost('/api/config', next);
      if (resp && resp.config) {
        state.config = resp.config;
        applyTheme(state.config);
      }
    } catch (e) {
      toast(`Failed to save config: ${e.message}`, true);
    }
  }

  // =========================================================================
  // 6. GFM Markdown Parser & Syntax Highlighter
  // =========================================================================

  function parseMarkdownBlocks(text) {
    const lines = String(text || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    const n = lines.length;
    const blocks = [];
    let i = 0;

    const parseFence = (t) => {
      const m = t.match(/^(`{3,}|~{3,})(.*)$/);
      if (!m) return null;
      return { ch: m[1][0], len: m[1].length, lang: m[2].trim() };
    };
    const isFenceClose = (t, ch, minLen) => {
      let c = 0;
      while (c < t.length && t[c] === ch) c++;
      return c >= minLen && t.slice(c).trim() === '';
    };
    const parseHeading = (t) => {
      const m = t.match(/^(#{1,6})\s+(.*)$/);
      return m ? { level: m[1].length, text: m[2].trim() } : null;
    };
    const isHr = (t) => /^([-*_])(?:\s*\1){2,}\s*$/.test(t);
    const parseTableSep = (line) => {
      const trimmed = line.trim();
      if (!trimmed.includes('|') && !trimmed.includes('-')) return null;
      const cells = splitTableRow(line);
      if (!cells.length) return null;
      const aligns = [];
      for (const c of cells) {
        const s = c.trim();
        if (!/^:?-{2,}:?$/.test(s)) return null;
        if (s.startsWith(':') && s.endsWith(':')) aligns.push('center');
        else if (s.endsWith(':')) aligns.push('right');
        else aligns.push('left');
      }
      return aligns;
    };
    const splitTableRow = (line) => {
      let s = line.trim();
      if (s.startsWith('|')) s = s.slice(1);
      if (s.endsWith('|')) s = s.slice(0, -1);
      const cells = [];
      let cur = '';
      for (let k = 0; k < s.length; k++) {
        if (s[k] === '\\' && k + 1 < s.length && s[k + 1] === '|') {
          cur += '|';
          k++;
        } else if (s[k] === '|') {
          cells.push(cur.trim());
          cur = '';
        } else {
          cur += s[k];
        }
      }
      cells.push(cur.trim());
      return cells;
    };
    const parseListItem = (line) => {
      const m = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/);
      if (!m) return null;
      const indent = Math.floor(m[1].length / 2);
      const marker = m[2];
      if (/^\d/.test(marker)) {
        return { ordered: true, indent, num: marker.replace(/[.)]$/, ''), text: m[3] };
      }
      return { ordered: false, indent, text: m[3] };
    };

    while (i < n) {
      const line = lines[i];
      const trimmed = line.trim();
      if (!trimmed) { i++; continue; }

      const fence = parseFence(trimmed);
      if (fence) {
        i++;
        const codeLines = [];
        while (i < n) {
          if (isFenceClose(lines[i].trim(), fence.ch, fence.len)) { i++; break; }
          codeLines.push(lines[i]);
          i++;
        }
        blocks.push({ type: 'code', lang: fence.lang, code: codeLines.join('\n') });
        continue;
      }

      if (trimmed.startsWith('$$')) {
        if (trimmed.length > 4 && trimmed.endsWith('$$')) {
          blocks.push({ type: 'math', expr: trimmed.slice(2, -2).trim() });
          i++;
          continue;
        }
        let scan = i + 1;
        const mLines = trimmed.slice(2).trim() ? [trimmed.slice(2).trim()] : [];
        let closed = false;
        while (scan < n) {
          const cand = lines[scan].trim();
          if (cand.endsWith('$$')) {
            const bef = cand.slice(0, -2).trim();
            if (bef) mLines.push(bef);
            closed = true;
            scan++;
            break;
          }
          mLines.push(lines[scan]);
          scan++;
        }
        if (closed) {
          blocks.push({ type: 'math', expr: mLines.join('\n') });
          i = scan;
          continue;
        }
      }

      const heading = parseHeading(trimmed);
      if (heading) {
        blocks.push({ type: 'heading', level: heading.level, text: heading.text });
        i++;
        continue;
      }

      if (isHr(trimmed)) {
        blocks.push({ type: 'divider' });
        i++;
        continue;
      }

      if (i + 1 < n && line.includes('|')) {
        const aligns = parseTableSep(lines[i + 1]);
        if (aligns) {
          const headers = splitTableRow(line);
          i += 2;
          const rows = [];
          while (i < n) {
            const rLine = lines[i];
            const rt = rLine.trim();
            if (!rt || !rLine.includes('|') || parseFence(rt) || parseHeading(rt) || rt.startsWith('>')) break;
            const cells = splitTableRow(rLine);
            while (cells.length < headers.length) cells.push('');
            rows.push(cells.slice(0, headers.length));
            i++;
          }
          blocks.push({ type: 'table', headers, aligns, rows });
          continue;
        }
      }

      if (trimmed.startsWith('>')) {
        const q = [];
        while (i < n) {
          const qt = lines[i].trim();
          if (!qt.startsWith('>')) break;
          q.push(qt.slice(1).replace(/^ /, ''));
          i++;
        }
        blocks.push({ type: 'quote', text: q.join('\n') });
        continue;
      }

      const firstList = parseListItem(line);
      if (firstList) {
        const items = [firstList];
        i++;
        while (i < n) {
          const nl = lines[i];
          const nt = nl.trim();
          if (!nt) {
            if (i + 1 < n && parseListItem(lines[i + 1])) { i++; continue; }
            break;
          }
          const nextItem = parseListItem(nl);
          if (nextItem) { items.push(nextItem); i++; continue; }
          if ((nl.startsWith('  ') || nl.startsWith('\t')) && !parseFence(nt) && !parseHeading(nt) && !nt.startsWith('>')) {
            items[items.length - 1].text += ' ' + nt;
            i++;
            continue;
          }
          break;
        }
        blocks.push({ type: 'list', items });
        continue;
      }

      // Standalone image line ![alt](src)
      const imgMatch = trimmed.match(/^!\[([^\]]*)\]\(([^)]+)\)$/);
      if (imgMatch) {
        blocks.push({ type: 'image', alt: imgMatch[1], src: imgMatch[2].trim() });
        i++;
        continue;
      }

      const pLines = [line];
      i++;
      while (i < n) {
        const nl = lines[i];
        const nt = nl.trim();
        if (!nt || parseFence(nt) || parseHeading(nt) || isHr(nt) || nt.startsWith('>') || nt.startsWith('$$') || parseListItem(nl) || /^!\[([^\]]*)\]\(([^)]+)\)$/.test(nt)) {
          break;
        }
        if (i + 1 < n && nl.includes('|') && parseTableSep(lines[i + 1])) break;
        pLines.push(nl);
        i++;
      }
      blocks.push({ type: 'paragraph', text: pLines.join('\n') });
    }
    return blocks;
  }

  function parseFileLinkTarget(rawUrl) {
    let u = String(rawUrl || '').trim();
    if (!u) return null;
    const isFileUrl = /^file:\/\//i.test(u);
    const isAbsPath = u.startsWith('/') && !u.startsWith('//');
    const isTildePath = u.startsWith('~/');
    if (!isFileUrl && !isAbsPath && !isTildePath) return null;

    if (isFileUrl) {
      u = u.replace(/^file:\/\//i, '');
      if (u.startsWith('localhost/')) u = u.slice('localhost'.length);
    }
    let lineSpec = '';
    const hashIdx = u.indexOf('#');
    if (hashIdx >= 0) {
      lineSpec = u.slice(hashIdx + 1);
      u = u.slice(0, hashIdx);
    } else {
      const colMatch = u.match(/:(\d+(?:-\d+)?)$/);
      if (colMatch) {
        lineSpec = 'L' + colMatch[1];
        u = u.slice(0, colMatch.index);
      }
    }
    try {
      u = decodeURIComponent(u);
    } catch (_) {}
    if (!u) return null;
    return { path: u, lineSpec };
  }

  function renderInlineLinkLabel(label) {
    const raw = String(label || '');
    const codeRe = /`([^`\n]+)`/g;
    let out = '';
    let last = 0;
    let m;
    while ((m = codeRe.exec(raw)) !== null) {
      if (m.index > last) out += escHtml(raw.slice(last, m.index));
      out += `<code class="md-inline-code">${escHtml(m[1])}</code>`;
      last = m.index + m[0].length;
    }
    if (last < raw.length) out += escHtml(raw.slice(last));
    return out
      .replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
      .replace(/__([^_\n]+)__/g, '<strong>$1</strong>');
  }

  function renderInlineTextChunk(chunk) {
    let out = escHtml(chunk);
    // Bare https:// or file:/// URLs
    out = out.replace(/(^|[\s(])((?:https?:\/\/|file:\/\/\/)[^\s<)]+)/g, (full, pre, url) => {
      const cleanUrl = url.replace(/[.,;:!?]+$/, '');
      const trail = url.slice(cleanUrl.length);
      const fileTarget = parseFileLinkTarget(cleanUrl);
      if (fileTarget) {
        const display = shortenPath(fileTarget.path) + (fileTarget.lineSpec ? `#${fileTarget.lineSpec}` : '');
        return `${pre}<a class="md-link md-file-link" href="#" data-open-file="${escHtml(fileTarget.path)}" data-file-line="${escHtml(fileTarget.lineSpec)}" title="${escHtml(cleanUrl)}">${escHtml(display)}</a>${trail}`;
      }
      return `${pre}<a class="md-link" href="${escHtml(cleanUrl)}" target="_blank" rel="noopener noreferrer">${escHtml(cleanUrl)}</a>${trail}`;
    });
    // Bold, Italic, Strike
    out = out.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
    out = out.replace(/__([^_\n]+)__/g, '<strong>$1</strong>');
    out = out.replace(/~~([^~\n]+)~~/g, '<del>$1</del>');
    out = out.replace(/(^|[^*\w])\*([^*\n]+)\*(?!\*)/g, '$1<em>$2</em>');
    return out;
  }

  function renderInlineMarkdown(text) {
    // Parse images, markdown links (including backtick labels [`file.rs`](url)), and standalone backticks in one pass.
    const str = String(text || '');
    const tokenRe = /!\[([^\]]*)\]\(([^)\s]+)\)|\[((?:`[^`\n]+`|\\.|[^\]])+)\]\(([^)\s]+)\)|`([^`\n]+)`/g;
    let out = '';
    let idx = 0;
    let m;
    while ((m = tokenRe.exec(str)) !== null) {
      if (m.index > idx) {
        out += renderInlineTextChunk(str.slice(idx, m.index));
      }
      if (m[1] !== undefined) {
        const alt = escHtml(m[1]);
        const resolved = resolveInlineImageSrc(m[2]);
        out += `<img class="md-inline-img" src="${escHtml(resolved)}" alt="${alt}" style="max-width:100%;max-height:360px;border-radius:6px;display:block;margin:6px 0;cursor:zoom-in;" data-lightbox="${escHtml(resolved)}">`;
      } else if (m[3] !== undefined) {
        const labelHtml = renderInlineLinkLabel(m[3]);
        const rawUrl = String(m[4] || '').trim();
        const fileTarget = parseFileLinkTarget(rawUrl);
        if (fileTarget) {
          out += `<a class="md-link md-file-link" href="#" data-open-file="${escHtml(fileTarget.path)}" data-file-line="${escHtml(fileTarget.lineSpec)}" title="${escHtml(rawUrl)}"><svg viewBox="0 0 14 16" width="11" height="12" fill="none" stroke="currentColor" stroke-width="1.35" aria-hidden="true"><path d="M2.5 1.5h6l3 3v10h-9z"/><path d="M8.5 1.5v3h3"/></svg>${labelHtml}</a>`;
        } else if (/^https?:\/\//i.test(rawUrl)) {
          out += `<a class="md-link" href="${escHtml(rawUrl)}" target="_blank" rel="noopener noreferrer">${labelHtml}</a>`;
        } else {
          out += `${labelHtml} (${escHtml(rawUrl)})`;
        }
      } else if (m[5] !== undefined) {
        out += `<code class="md-inline-code">${escHtml(m[5])}</code>`;
      }
      idx = m.index + m[0].length;
    }
    if (idx < str.length) {
      out += renderInlineTextChunk(str.slice(idx));
    }
    return out;
  }

  function resolveInlineImageSrc(src) {
    const s = String(src || '').trim();
    if (/^https?:\/\//i.test(s) || /^data:/i.test(s)) return s;
    return mediaUrl(s);
  }

  function highlightCodeHtml(code, lang) {
    const l = String(lang || '').toLowerCase();
    const text = String(code || '');
    const kwSet = new Set([
      'fn', 'let', 'mut', 'pub', 'struct', 'enum', 'impl', 'trait', 'match', 'if', 'else', 'for', 'while', 'loop', 'return',
      'use', 'mod', 'crate', 'const', 'static', 'async', 'await', 'type', 'where', 'true', 'false', 'None', 'Some', 'Ok', 'Err',
      'function', 'var', 'class', 'extends', 'import', 'export', 'from', 'default', 'try', 'catch', 'finally', 'throw', 'new',
      'def', 'elif', 'pass', 'with', 'as', 'lambda', 'yield', 'in', 'not', 'and', 'or', 'is', 'self', 'Self',
      'func', 'var', 'private', 'public', 'internal', 'guard', 'switch', 'case', 'break', 'continue', 'defer',
      'SELECT', 'FROM', 'WHERE', 'INSERT', 'UPDATE', 'DELETE', 'JOIN', 'ON', 'AS', 'ORDER', 'BY', 'GROUP', 'LIMIT',
    ]);
    const tokenRe = /(\/\/[^\n]*|#[^\n]*|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|\b\d+(?:\.\d+)?\b|\b[A-Za-z_][A-Za-z0-9_]*\b)/g;
    let out = '';
    let last = 0;
    let m;
    while ((m = tokenRe.exec(text)) !== null) {
      if (m.index > last) out += escHtml(text.slice(last, m.index));
      const tok = m[0];
      if (tok.startsWith('//') || tok.startsWith('/*') || (tok.startsWith('#') && !['c', 'cpp', 'rust'].includes(l))) {
        out += `<span class="tok-com">${escHtml(tok)}</span>`;
      } else if (tok.startsWith('"') || tok.startsWith("'") || tok.startsWith('`')) {
        out += `<span class="tok-str">${escHtml(tok)}</span>`;
      } else if (/^\d/.test(tok)) {
        out += `<span class="tok-num">${escHtml(tok)}</span>`;
      } else if (kwSet.has(tok)) {
        out += `<span class="tok-kw">${escHtml(tok)}</span>`;
      } else if (/^[A-Z][A-Za-z0-9_]*$/.test(tok)) {
        out += `<span class="tok-type">${escHtml(tok)}</span>`;
      } else {
        out += escHtml(tok);
      }
      last = m.index + tok.length;
    }
    if (last < text.length) out += escHtml(text.slice(last));
    return out;
  }

  function renderMarkdownHtml(text) {
    const blocks = parseMarkdownBlocks(text);
    const html = blocks.map(b => {
      if (b.type === 'heading') {
        return `<div class="md-h${b.level}">${renderInlineMarkdown(b.text)}</div>`;
      }
      if (b.type === 'paragraph') {
        return `<p class="md-p">${renderInlineMarkdown(b.text)}</p>`;
      }
      if (b.type === 'divider') {
        return `<hr class="md-divider">`;
      }
      if (b.type === 'math') {
        return `<div class="md-math-block">${escHtml(b.expr)}</div>`;
      }
      if (b.type === 'quote') {
        return `<div class="md-blockquote"><div class="md-blockquote-rail"></div><div class="md-blockquote-body">${renderInlineMarkdown(b.text)}</div></div>`;
      }
      if (b.type === 'list') {
        const lis = b.items.map(it => {
          const pad = Math.min(it.indent, 3) * 18 + (it.ordered ? 0 : 4);
          const bullet = it.ordered ? `${escHtml(it.num)}.` : (it.indent > 0 ? '◦' : '•');
          return `<div class="md-list-item" style="padding-left:${pad}px;"><span class="md-list-bullet">${bullet}</span><div class="md-list-text">${renderInlineMarkdown(it.text)}</div></div>`;
        }).join('');
        return `<div class="md-list">${lis}</div>`;
      }
      if (b.type === 'code') {
        const codeId = 'code-' + Math.random().toString(36).slice(2, 10);
        return `<div class="code-card" data-code-id="${codeId}">
          <div class="code-card-scroll"><pre><code>${highlightCodeHtml(b.code, b.lang)}</code></pre></div>
          <div class="code-card-actions">
            ${b.lang ? `<span class="code-lang-tag">${escHtml(b.lang.toLowerCase())}</span>` : ''}
            <button class="code-copy-btn" type="button" data-copy-code="${escHtml(b.code)}">Copy</button>
          </div>
        </div>`;
      }
      if (b.type === 'table') {
        const ths = b.headers.map((h, ci) => `<th style="text-align:${b.aligns[ci] || 'left'}">${renderInlineMarkdown(h)}</th>`).join('');
        const trs = b.rows.map(row => {
          const tds = b.headers.map((_, ci) => `<td style="text-align:${b.aligns[ci] || 'left'}">${renderInlineMarkdown(row[ci] || '')}</td>`).join('');
          return `<tr>${tds}</tr>`;
        }).join('');
        return `<div class="md-table-wrap"><table class="md-table"><thead><tr>${ths}</tr></thead><tbody>${trs}</tbody></table></div>`;
      }
      if (b.type === 'image') {
        const src = resolveInlineImageSrc(b.src);
        return `<div class="media-card"><div class="media-img-wrap" data-lightbox="${escHtml(src)}"><img src="${escHtml(src)}" alt="${escHtml(b.alt)}"></div>${b.alt ? `<div class="media-caption">${escHtml(b.alt)}</div>` : ''}</div>`;
      }
      return '';
    }).join('');
    return `<div class="md-content">${html}</div>`;
  }

  // =========================================================================
  // 7. Transcript Grouping & Thread View Renderer
  // =========================================================================

  function classifyStep(item) {
    if (item.kind === 'thinking') return 'thinking';
    if ((item.addedLines || 0) > 0 || (item.removedLines || 0) > 0) return 'edit';
    const key = String(item.toolName || item.title || '').toLowerCase();
    if (/edit|write|patch|replace|create_file/.test(key)) return 'edit';
    if (/bash|shell|exec|run_command|command|terminal/.test(key) || key === 'run' || key === 'zsh' || key === 'sh') return 'command';
    if (/read|view_file|cat|inspect/.test(key) || key === 'view') return 'read';
    if (/grep|glob|search|find|list_dir/.test(key) || key === 'rg') return 'search';
    if (/web|fetch|curl|http|browser|url/.test(key)) return 'web';
    if (/subagent|agent|spawn|delegate|task/.test(key)) return 'subagent';
    return 'tool';
  }

  function stepVerb(item, cat) {
    switch (cat) {
      case 'thinking': return 'Thought';
      case 'command': return 'Ran';
      case 'edit': return 'Edited';
      case 'read': return 'Read';
      case 'search': return 'Searched';
      case 'web': return 'Fetched';
      case 'subagent': return 'Subagent';
      default: return String(item.toolName || '').trim() || 'Tool';
    }
  }

  function workSummary(steps) {
    const c = { thinking: 0, command: 0, edit: 0, read: 0, search: 0, web: 0, subagent: 0, tool: 0 };
    for (const s of steps) c[classifyStep(s)]++;
    const parts = [];
    if (c.command) parts.push(c.command === 1 ? 'ran 1 command' : `ran ${c.command} commands`);
    if (c.edit) parts.push(c.edit === 1 ? 'edited 1 file' : `edited ${c.edit} files`);
    if (c.read) parts.push(c.read === 1 ? 'read 1 file' : `read ${c.read} files`);
    if (c.search) parts.push(c.search === 1 ? '1 search' : `${c.search} searches`);
    if (c.web) parts.push(c.web === 1 ? '1 web call' : `${c.web} web calls`);
    if (c.subagent) parts.push(c.subagent === 1 ? 'started 1 subagent' : `started ${c.subagent} subagents`);
    if (c.tool) parts.push(c.tool === 1 ? 'called 1 tool' : `called ${c.tool} tools`);
    if (!parts.length && c.thinking) parts.push(c.thinking === 1 ? 'thought' : `${c.thinking} thoughts`);
    return parts.join(', ');
  }

  function buildThreadRows(items, working) {
    const rows = [];
    let stepBatch = [];
    const flushWork = () => {
      if (!stepBatch.length) return;
      const totalMs = stepBatch.reduce((acc, s) => acc + (s.durationMs || 0), 0);
      rows.push({
        type: 'workBlock',
        id: stepBatch[0].id,
        steps: stepBatch,
        summary: workSummary(stepBatch),
        totalDurationMs: totalMs,
      });
      stepBatch = [];
    };

    let idx = 0;
    while (idx < items.length) {
      const item = items[idx];
      if (item.isPeer) {
        flushWork();
        const from = String(item.peerFrom || '').trim() || 'Peer';
        const following = [];
        let scan = idx + 1;
        if (item.kind === 'prompt') {
          while (scan < items.length && items[scan].kind !== 'prompt') {
            following.push(items[scan]);
            scan++;
          }
          rows.push({ type: 'peerTurn', id: item.id, from, prompt: item, items: following });
        } else {
          following.push(item);
          while (scan < items.length && items[scan].isPeer && items[scan].kind !== 'prompt') {
            following.push(items[scan]);
            scan++;
          }
          rows.push({ type: 'peerTurn', id: item.id, from, prompt: null, items: following });
        }
        idx = scan;
        continue;
      }

      if (item.kind === 'thinking' || item.kind === 'tool') {
        stepBatch.push(item);
      } else {
        flushWork();
        rows.push({ type: item.kind, id: item.id, item });
      }
      idx++;
    }

    const hasRunning = stepBatch.some(s => ['running', 'working'].includes(String(s.status || '').toLowerCase()));
    if (stepBatch.length && (working || hasRunning)) {
      return { rows, trailingActiveSteps: stepBatch };
    }
    flushWork();
    return { rows, trailingActiveSteps: [] };
  }

  function renderStepRowHtml(item) {
    const cat = classifyStep(item);
    const verb = stepVerb(item, cat);
    let target = String(item.title || '').trim();
    if (!target) {
      const firstLine = String(item.text || '').split('\n').find(l => l.trim());
      target = firstLine ? firstLine.trim() : '';
    }
    const diff = String(item.diffPreview || '').trim();
    const rawText = String(item.text || '').trim();
    const hasDetail = Boolean(diff || rawText);
    const isExpanded = state.expandedSteps.has(item.id);

    let markCls = 'step-mark-dot';
    if (cat === 'thinking') markCls = 'step-mark-thought';
    else if (cat === 'edit') markCls = 'step-mark-edit';
    else if (cat === 'subagent') markCls = 'step-mark-subagent';

    let detailHtml = '';
    if (isExpanded && hasDetail) {
      let inner = '';
      if (diff) {
        const lines = diff.split('\n').map(line => {
          let cls = 'diff-line';
          if (line.startsWith('+') && !line.startsWith('+++')) cls += ' is-add';
          else if (line.startsWith('-') && !line.startsWith('---')) cls += ' is-del';
          else if (line.startsWith('@@')) cls += ' is-hunk';
          return `<div class="${cls}">${escHtml(line || ' ')}</div>`;
        }).join('');
        inner = `<div class="diff-preview">${lines}</div>`;
      } else if (item.kind === 'thinking') {
        inner = `<div class="step-thought-text">${escHtml(rawText)}</div>`;
      } else {
        inner = `<pre class="step-raw-text">${escHtml(rawText)}</pre>`;
      }
      detailHtml = `<div class="step-detail"><div class="step-detail-rail"></div><div class="step-detail-body">${inner}</div></div>`;
    }

    return `<div class="step-item">
      <button class="step-row-btn${hasDetail ? ' has-detail' : ''}" type="button" data-toggle-step="${escHtml(item.id)}" ${hasDetail ? '' : 'disabled'}>
        <span class="step-mark"><span class="${markCls}"></span></span>
        <span class="step-verb">${escHtml(verb)}</span>
        ${target && target.toLowerCase() !== verb.toLowerCase() ? `<span class="step-target">${escHtml(target)}</span>` : ''}
        ${item.addedLines > 0 ? `<span class="step-added">+${item.addedLines}</span>` : ''}
        ${item.removedLines > 0 ? `<span class="step-removed">−${item.removedLines}</span>` : ''}
        <span class="step-spacer"></span>
        ${item.durationMs > 0 ? `<span class="step-duration">${escHtml(formatDurationMs(item.durationMs))}</span>` : ''}
        ${hasDetail ? `<svg class="fold-chevron" style="${isExpanded ? 'transform:rotate(90deg)' : ''}" viewBox="0 0 8 10"><path d="M2 1.5L6 5 2 8.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>` : ''}
      </button>
      ${detailHtml}
    </div>`;
  }

  function renderWorkBlockHtml(group) {
    const isOpen = state.expandedWorkBlocks.has(group.id);
    const title = group.totalDurationMs > 0 ? `Worked for ${formatDurationMs(group.totalDurationMs)}` : 'Worked';
    return `<div class="work-block">
      <button class="fold-trigger${isOpen ? ' is-open' : ''}" type="button" data-toggle-work="${escHtml(group.id)}">
        <span class="fold-title">${escHtml(title)}</span>
        <svg class="fold-chevron" viewBox="0 0 8 10"><path d="M2 1.5L6 5 2 8.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>
        ${group.summary ? `<span class="fold-summary">${escHtml(group.summary)}</span>` : ''}
      </button>
      ${isOpen ? `<div class="work-steps-list">${group.steps.map(renderStepRowHtml).join('')}</div>` : ''}
    </div>`;
  }

  function renderMediaItemHtml(item) {
    const path = item.mediaPath;
    if (!path) {
      return `<div class="media-card"><div class="media-file-wrap"><pre class="step-raw-text">${escHtml(item.text)}</pre></div></div>`;
    }
    const ext = fileExtension(path);
    const url = mediaUrl(path);
    const caption = String(item.text || '').trim();
    if (MEDIA_EXTS.image.has(ext)) {
      return `<div class="media-card">
        <div class="media-img-wrap" data-lightbox="${escHtml(url)}"><img src="${escHtml(url)}" alt="${escHtml(caption || path)}" loading="lazy"></div>
        ${caption ? `<div class="media-caption">${escHtml(caption)}</div>` : ''}
      </div>`;
    }
    if (MEDIA_EXTS.audio.has(ext)) {
      return `<div class="media-card"><div class="media-audio-wrap">
        <div style="font-size:12px;color:var(--text-secondary)">${escHtml(shortenPath(path))}</div>
        <audio controls preload="metadata" src="${escHtml(url)}"></audio>
        ${caption ? `<div style="font-size:12px;color:var(--text-secondary)">${escHtml(caption)}</div>` : ''}
      </div></div>`;
    }
    if (MEDIA_EXTS.video.has(ext)) {
      return `<div class="media-card"><div class="media-video-wrap">
        <video controls preload="metadata" src="${escHtml(url)}"></video>
        ${caption ? `<div style="font-size:12px;color:var(--text-secondary)">${escHtml(caption)}</div>` : ''}
      </div></div>`;
    }
    const name = path.split('/').pop() || path;
    return `<div class="media-card">
      <button class="inline-file-card" type="button" data-open-file="${escHtml(path)}" data-file-line="">
        <svg viewBox="0 0 16 18" width="16" height="18" fill="none" stroke="var(--accent)" stroke-width="1.4" aria-hidden="true"><path d="M2.5 1.5h7.5l3.5 3.5v11.5h-11z"/><path d="M10 1.5v3.5h3.5"/></svg>
        <span class="inline-file-card-meta">
          <span class="inline-file-card-name">${escHtml(name)}</span>
          <span class="inline-file-card-path">${escHtml(shortenPath(path))}</span>
        </span>
      </button>
      ${caption ? `<div class="media-caption">${escHtml(caption)}</div>` : ''}
    </div>`;
  }

  function renderFaultBarHtml(title, msg, dismissKey = null) {
    return `<div class="fault-bar">
      <div class="fault-rail"></div>
      <div class="fault-body">
        ${title ? `<div class="fault-title">${escHtml(title)}</div>` : ''}
        <div class="fault-msg">${escHtml(msg)}</div>
      </div>
      ${dismissKey ? `<button class="fault-dismiss" type="button" data-dismiss-error="${escHtml(dismissKey)}" title="Dismiss">✕</button>` : ''}
    </div>`;
  }

  function renderThreadRowHtml(row) {
    if (row.type === 'prompt') {
      const item = row.item;
      return `<div class="prompt-row">
        <div class="prompt-bubble-stack">
          <div class="prompt-bubble">${escHtml(item.text)}<button class="prompt-copy-btn" type="button" data-copy-prompt="${escHtml(item.text)}">Copy</button></div>
          ${item.steered ? `<div class="prompt-meta-label">Steered</div>` : ''}
        </div>
      </div>`;
    }
    if (row.type === 'workBlock') return renderWorkBlockHtml(row);
    if (row.type === 'reply') return renderMarkdownHtml(row.item.text);
    if (row.type === 'media') return renderMediaItemHtml(row.item);
    if (row.type === 'error') return renderFaultBarHtml(row.item.title || null, row.item.text, null);
    if (row.type === 'peerTurn') {
      const isOpen = state.expandedPeerTurns.has(row.id);
      let innerHtml = '';
      if (isOpen) {
        const sub = buildThreadRows(row.items, false);
        const promptPart = row.prompt ? `<div class="peer-prompt-text">${escHtml(row.prompt.text)}</div>` : '';
        innerHtml = `<div class="peer-body"><div class="peer-rail"></div><div class="peer-inner">${promptPart}${sub.rows.map(renderThreadRowHtml).join('')}</div></div>`;
      }
      return `<div class="peer-turn">
        <button class="fold-trigger${isOpen ? ' is-open' : ''}" type="button" data-toggle-peer="${escHtml(row.id)}">
          <span class="fold-title">From ${escHtml(row.from)}</span>
          <svg class="fold-chevron" viewBox="0 0 8 10"><path d="M2 1.5L6 5 2 8.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>
        </button>
        ${innerHtml}
      </div>`;
    }
    return '';
  }

  function formatLiveHeadline(startedMs, stepsCount) {
    const parts = ['Working'];
    if (startedMs > 0) {
      const sec = Math.max(0, Math.floor((Date.now() - startedMs) / 1000));
      parts.push(formatDurationSec(sec));
    }
    if (stepsCount > 0) {
      parts.push(`${stepsCount} ${stepsCount === 1 ? 'step' : 'steps'}`);
    }
    return parts.join(' · ');
  }

  function renderThreadView(force = false) {
    const session = currentSession();
    const threadView = document.getElementById('thread-view');
    const termView = document.getElementById('terminal-view');
    const emptyStage = document.getElementById('empty-stage');

    if (!session) {
      threadView.hidden = true;
      termView.hidden = true;
      emptyStage.hidden = false;
      return;
    }

    emptyStage.hidden = true;
    const isThread = session.viewMode === 'thread';
    threadView.hidden = !isThread;
    termView.hidden = isThread;
    if (!isThread) {
      renderComposer();
      return;
    }

    const tr = state.transcriptCache.get(session.id) || {
      items: [],
      running_tasks: [],
      terminal_error: '',
      live_thought: '',
      work_started_at_ms: 0,
      active_step_count: 0,
    };
    const items = tr.items || [];
    const runningTasks = tr.running_tasks || tr.runningTasks || [];
    const terminalError = state.dismissedErrors.has(session.id) ? '' : String(tr.terminal_error || tr.terminalError || '').trim();
    const liveThought = String(tr.live_thought || tr.liveThought || '').trim();
    const workStartedMs = Number(tr.work_started_at_ms || tr.workStartedAtMs || session.turnStartedAtMs || 0);
    const activeSteps = Number(tr.active_step_count || tr.activeStepCount || 0);
    const working = isSessionWorking(session);
    const queued = state.queuedPrompts.get(session.id) || [];

    const sig = JSON.stringify({
      id: session.id,
      status: session.status,
      itemsLen: items.length,
      lastItem: items.length ? items[items.length - 1] : null,
      liveThought,
      workStartedMs,
      activeSteps,
      tasks: runningTasks.length,
      queued,
      terminalError,
      ew: [...state.expandedWorkBlocks],
      es: [...state.expandedSteps],
      ep: [...state.expandedPeerTurns],
      elw: state.expandedLiveWork,
      ert: state.expandedRunningTasks,
      et: [...state.expandedTaskIds],
    });

    if (!force && sig === state.lastThreadSig) {
      renderComposer();
      return;
    }
    state.lastThreadSig = sig;

    const col = document.getElementById('thread-column');
    const parsed = buildThreadRows(items, working);
    const showLiveStrip = working || parsed.trailingActiveSteps.length > 0 || Boolean(liveThought) || runningTasks.length > 0;

    if (!items.length && !showLiveStrip && !queued.length && !terminalError) {
      const mName = displayModelName(session.model);
      col.innerHTML = `<div class="thread-empty-state">
        <div style="color:var(--text-tertiary)">${harnessMarkSvg(session.harness, 26)}</div>
        <div class="thread-empty-title">${escHtml(displayTitleForSession(session) || 'Ready')}</div>
        ${mName ? `<div class="effort-aura ${effortClass(session.effort)}" style="font-size:12px;font-weight:500">${escHtml(mName)}</div>` : ''}
        <div class="thread-empty-sub">Send a message below or switch to Terminal.</div>
      </div>`;
    } else {
      let html = parsed.rows.map(renderThreadRowHtml).join('');

      if (showLiveStrip) {
        let liveHtml = '';
        if (working || parsed.trailingActiveSteps.length > 0 || liveThought) {
          const stepTotal = Math.max(activeSteps, parsed.trailingActiveSteps.length);
          const canExpand = parsed.trailingActiveSteps.length > 0 || Boolean(liveThought);
          liveHtml += `<button class="live-headline-btn" type="button" data-toggle-live-work="1" ${canExpand ? '' : 'disabled'}>
            <span class="pulse-dot${working ? ' active' : ''}"></span>
            <span class="live-headline-text" id="live-working-clock" data-started-ms="${workStartedMs}" data-steps="${stepTotal}">${escHtml(formatLiveHeadline(workStartedMs, stepTotal))}</span>
            ${canExpand ? `<svg class="fold-chevron" style="${state.expandedLiveWork ? 'transform:rotate(90deg)' : ''}" viewBox="0 0 8 10"><path d="M2 1.5L6 5 2 8.5" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>` : ''}
          </button>`;
          if (liveThought && !state.expandedLiveWork) {
            const firstLine = liveThought.split('\n').find(l => l.trim()) || liveThought;
            liveHtml += `<div class="live-thought-preview">${escHtml(firstLine.slice(0, 180))}</div>`;
          }
          if (state.expandedLiveWork) {
            if (liveThought) {
              liveHtml += `<div class="step-detail"><div class="step-detail-rail"></div><div class="step-detail-body"><div class="step-thought-text">${escHtml(liveThought)}</div></div></div>`;
            }
            if (parsed.trailingActiveSteps.length) {
              liveHtml += `<div class="work-steps-list">${parsed.trailingActiveSteps.map(renderStepRowHtml).join('')}</div>`;
            }
          }
        }
        if (runningTasks.length > 0) {
          const tasksHtml = runningTasks.map(t => {
            const tOpen = state.expandedTaskIds.has(t.id);
            const tSec = t.startedAtMs > 0 ? formatDurationSec(Math.floor((Date.now() - t.startedAtMs) / 1000)) : '';
            const label = [t.kind || 'Subagent', t.title, t.stepCount ? `${t.stepCount} steps` : '', tSec].filter(Boolean).join(' · ');
            return `<div class="subagent-strip">
              <button class="live-headline-btn" type="button" data-toggle-task="${escHtml(t.id)}">
                <span class="step-mark"><span class="step-mark-subagent"></span></span>
                <span class="live-headline-text">${escHtml(label)}</span>
              </button>
              ${tOpen ? `<div class="subagent-task-detail">${t.model ? `<div>Model: ${escHtml(displayModelName(t.model))}</div>` : ''}${t.subtitle ? `<div>${escHtml(t.subtitle)}</div>` : ''}</div>` : ''}
            </div>`;
          }).join('');
          liveHtml += tasksHtml;
        }
        html += `<div class="live-section">${liveHtml}</div>`;
      }

      if (queued.length) {
        html += queued.map((qText, qi) => `<div class="prompt-row">
          <div class="prompt-bubble-stack">
            <div class="prompt-bubble is-queued">${escHtml(qText)}</div>
            <button class="queued-send-btn" type="button" data-send-queued="${qi}">Queued · Send now</button>
          </div>
        </div>`).join('');
      }

      if (terminalError) {
        html += renderFaultBarHtml(null, terminalError, session.id);
      }
      col.innerHTML = html;
    }

    if (state.isNearBottom) {
      const scroller = document.getElementById('thread-scroll');
      scroller.scrollTop = scroller.scrollHeight;
    }
    updateScrollLatestButton();
    renderComposer();
  }

  function updateScrollLatestButton() {
    const scroller = document.getElementById('thread-scroll');
    const btn = document.getElementById('scroll-latest-btn');
    const dist = scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight;
    state.isNearBottom = dist <= 72;
    btn.hidden = state.isNearBottom || scroller.scrollHeight <= scroller.clientHeight + 20;
  }

  // =========================================================================
  // 8. Sidebar Renderer & Drag/Drop / Context Menus
  // =========================================================================

  function currentSession() {
    return state.sessions.find(s => s.id === state.selectedSessionId) || null;
  }

  function renderSidebar() {
    const container = document.getElementById('sidebar-categories');
    const selected = currentSession();
    const activeCat = selected ? selected.category : (state.categories[0] ? state.categories[0].name : null);

    // Group categories in exact server order; append any orphan categories cleanly.
    const catList = [...state.categories];
    const known = new Set(catList.map(c => c.name));
    for (const s of state.sessions) {
      if (s.category && !known.has(s.category)) {
        known.add(s.category);
        catList.push({ name: s.category, color: s.categoryColor || '#6fa6ff' });
      }
    }

    container.innerHTML = catList.map(cat => {
      const sessions = state.sessions.filter(s => s.category === cat.name);
      const isActive = cat.name === activeCat;
      const fullHex = resolvedCategoryHex(
        (state.config.categoryColors && state.config.categoryColors[cat.name]) || cat.color || '#6fa6ff'
      );
      const mutedHex = mixHex(fullHex, state.isLight ? '#66635a' : '#a6a39a', 0.5);

      const rowsHtml = sessions.map(s => {
        const isSel = s.id === state.selectedSessionId;
        const isMulti = state.selectedAgentIds.has(s.id) && (state.selectedAgentIds.size > 1 || !isSel);
        const exited = !s.alive || s.status === 'exited';
        const mName = displayModelName(s.model);
        const effCls = effortClass(s.effort);
        let statusHtml = '';
        if (s.attentionRequests && s.attentionRequests.length > 0) {
          statusHtml = `<span class="status-diamond" title="Needs attention"></span>`;
        } else if (exited) {
          statusHtml = `<span class="status-exited-bar" title="Exited"></span>`;
        } else if (s.status === 'working') {
          statusHtml = `<span class="status-working-dot" title="Working"></span>`;
        } else if (!isSel && (s.needsMe || s.unseen)) {
          statusHtml = `<span class="status-unseen-dot" title="Unread update"></span>`;
        }

        return `<button class="session-row${isSel ? ' is-selected' : ''}${isMulti ? ' is-multi-selected' : ''}${exited ? ' is-exited' : ''}" type="button" draggable="true" data-session-id="${escHtml(s.id)}">
          <span class="session-row-icon">${harnessMarkSvg(s.harness, 14)}</span>
          <span class="session-row-title">${escHtml(displayTitleForSession(s))}</span>
          ${mName ? `<span class="session-row-model effort-aura ${effCls}">${escHtml(mName)}</span>` : ''}
          <span class="session-row-status">${statusHtml}</span>
        </button>`;
      }).join('');

      return `<div class="cat-section${isActive ? ' is-active' : ''}" style="--cat-color:${escHtml(fullHex)};--cat-muted:${escHtml(mutedHex)}" data-category="${escHtml(cat.name)}">
        <div class="cat-header" draggable="true" data-cat-header="${escHtml(cat.name)}">
          <span class="cat-label">${escHtml(cat.name.toUpperCase())}</span>
        </div>
        <div class="cat-sessions">${rowsHtml}</div>
      </div>`;
    }).join('');

    const clearBtn = document.getElementById('sidebar-clear-pings-btn');
    if (clearBtn) {
      const unreadCount = state.sessions.filter(
        s => s.id !== state.selectedSessionId && s.status !== 'working' && (s.needsMe || s.unseen)
      ).length;
      clearBtn.hidden = unreadCount === 0;
    }

    if (state.config.previewsVisible) {
      renderPreviewStrip();
    }
  }

  function renderPreviewStrip() {
    const strip = document.getElementById('preview-strip');
    strip.innerHTML = state.sessions.map(s => {
      const sel = s.id === state.selectedSessionId;
      return `<button class="preview-card${sel ? ' is-selected' : ''}" type="button" data-preview-session="${escHtml(s.id)}">
        <div class="preview-card-hdr">
          ${harnessMarkSvg(s.harness, 13)}
          <span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escHtml(displayTitleForSession(s))}</span>
        </div>
        <div class="preview-card-cwd">${escHtml(shortenPath(s.cwd))}</div>
        <div class="preview-card-status">${escHtml(s.status || 'idle')}${s.model ? ' · ' + escHtml(displayModelName(s.model)) : ''}</div>
      </button>`;
    }).join('');
  }

  // =========================================================================
  // 9. Composer, Completions & Model/Effort Flyouts
  // =========================================================================

  function renderComposer() {
    const session = currentSession();
    if (!session) return;

    const card = document.getElementById('composer-card');
    const ta = document.getElementById('composer-textarea');
    const ph = document.getElementById('composer-placeholder');
    const footer = document.getElementById('composer-footer');
    const offerBtn = document.getElementById('offer-author-btn');
    const knob = document.getElementById('composer-view-knob');
    const actionBtn = document.getElementById('composer-action-btn');
    const iconSend = document.getElementById('action-icon-send');
    const iconStop = document.getElementById('action-icon-stop');

    const busy = isSessionWorking(session);
    const hasOffer = Boolean(session.offer && session.offer.text);
    const hasUnreadOffer = hasOffer && !session.offer.seen && !ta.value;

    card.classList.toggle('is-busy', busy);
    card.classList.toggle('has-offer', hasUnreadOffer);

    if (ta.value) {
      ph.hidden = true;
    } else {
      ph.hidden = false;
      ph.textContent = hasOffer ? session.offer.text : 'Message the agent';
    }

    if (hasOffer && session.offer.author && (!ta.value || ta.value === state.filledOfferText)) {
      offerBtn.hidden = false;
      offerBtn.textContent = `from ${session.offer.author}`;
    } else {
      offerBtn.hidden = true;
    }

    // Attachments
    const attStrip = document.getElementById('attachments-strip');
    if (state.attachments.length) {
      attStrip.hidden = false;
      attStrip.innerHTML = state.attachments.map((p, idx) => {
        const name = p.split('/').pop() || p;
        return `<span class="attachment-chip" title="${escHtml(p)}">
          <span class="attachment-chip-name">${escHtml(name)}</span>
          <button class="attachment-chip-rm" type="button" data-rm-attach="${idx}">✕</button>
        </span>`;
      }).join('');
    } else {
      attStrip.hidden = true;
      attStrip.innerHTML = '';
    }

    // Model + Effort bars + quick-key hint
    const mLabel = document.getElementById('model-picker-label');
    mLabel.textContent = displayModelName(session.model) || 'Model';
    mLabel.className = 'effort-aura ' + effortClass(session.effort);

    const mBars = document.getElementById('model-effort-bars');
    if (mBars) {
      const effNorm = normalizeEffort(session.effort);
      const litCount = effNorm === 'low' ? 1 : effNorm === 'medium' ? 2 : effNorm === 'high' ? 3 : (effNorm === 'xhigh' || effNorm === 'max') ? 4 : 0;
      mBars.className = 'effort-bars effort-aura ' + effortClass(session.effort);
      mBars.innerHTML = [4, 6, 8, 10].map((h, i) => `<span class="effort-bar${i < litCount ? ' is-lit' : ''}" style="height:${h}px"></span>`).join('');
    }
    const mKbd = document.getElementById('model-picker-kbd');
    if (mKbd) {
      mKbd.textContent = /mac/i.test(navigator.platform || '') ? '⌘J' : 'Ctrl+J';
    }

    knob.classList.toggle('is-thread', session.viewMode === 'thread');
    knob.setAttribute('aria-pressed', session.viewMode === 'thread' ? 'true' : 'false');

    // Context Ring
    const ringEl = document.getElementById('context-ring');
    if (session.contextTokens > 0 && session.contextWindow > 0) {
      const ratio = Math.min(1, Math.max(0, session.contextTokens / session.contextWindow));
      const pct = Math.round(ratio * 100);
      const r = 6.2;
      const circ = 2 * Math.PI * r;
      const dash = (ratio * circ).toFixed(2);
      const ringColor = ratio > 0.9 ? 'var(--fault)' : ratio > 0.75 ? 'var(--attention)' : 'var(--text-secondary)';
      ringEl.hidden = false;
      ringEl.title = `Context window: ${session.contextTokens} / ${session.contextWindow} tokens (${pct}%)`;
      ringEl.innerHTML = `<svg viewBox="0 0 16 16" width="15" height="15" aria-hidden="true">
        <circle cx="8" cy="8" r="${r}" fill="none" stroke="color-mix(in srgb, var(--text-primary) 15%, transparent)" stroke-width="2.2"/>
        <circle cx="8" cy="8" r="${r}" fill="none" stroke="${ringColor}" stroke-width="2.2" stroke-linecap="round"
          stroke-dasharray="${dash} ${circ.toFixed(2)}" transform="rotate(-90 8 8)"/>
      </svg><span>${pct}% · ${formatCompactTokens(session.contextTokens)} / ${formatCompactTokens(session.contextWindow)}</span>`;
    } else {
      ringEl.hidden = true;
    }

    const hasPayload = Boolean(ta.value.trim()) || state.attachments.length > 0;
    if (busy && !hasPayload) {
      actionBtn.className = 'is-stop';
      actionBtn.title = 'Stop agent (Esc)';
      iconSend.hidden = true;
      iconStop.hidden = false;
      actionBtn.disabled = false;
    } else if (hasPayload) {
      actionBtn.className = '';
      actionBtn.title = busy ? 'Queue message (Ctrl+Return to send now)' : 'Send message';
      iconSend.hidden = false;
      iconStop.hidden = true;
      actionBtn.disabled = false;
    } else {
      actionBtn.className = 'is-disabled';
      actionBtn.title = 'Send message';
      iconSend.hidden = false;
      iconStop.hidden = true;
      actionBtn.disabled = true;
    }

    if (busy) {
      const steer = String(session.queueMode || '').toLowerCase() === 'steer';
      footer.textContent = steer
        ? 'Return to steer · Ctrl-Return to interrupt and send · Esc to stop'
        : 'Return to queue · Ctrl-Return to send now · Esc to stop';
    } else if (hasOffer) {
      footer.textContent = 'Tab to accept · Tab again to send · Esc for the terminal';
    } else {
      footer.textContent = 'Return to send · Shift-Return for newline · Esc for the terminal';
    }
  }

  function autoGrowTextarea() {
    const ta = document.getElementById('composer-textarea');
    ta.style.height = 'auto';
    ta.style.height = Math.min(160, Math.max(24, ta.scrollHeight)) + 'px';
  }

  function resolvedHarnessCatalog() {
    const src = state.harnesses.length ? state.harnesses : FALLBACK_CATALOG;
    const fbMap = new Map(FALLBACK_CATALOG.map(h => [h.id, h]));
    return src.map(h => {
      const id = String(h.id || '').toLowerCase();
      const fb = fbMap.get(id);
      const models = (h.models && h.models.length) ? h.models : (fb ? fb.models : []);
      return { id, label: h.label || (fb ? fb.label : id), installed: h.installed !== false, models, modes: h.modes || [] };
    }).filter(h => h.models.length > 0 || h.id === 'shell');
  }

  function updateCompletions() {
    const ta = document.getElementById('composer-textarea');
    const pop = document.getElementById('completion-popover');
    const val = ta.value;
    if (state.completionDismissed || !val.startsWith('/') || val.includes(' ') || val.includes('\n')) {
      state.completionItems = [];
      pop.hidden = true;
      return;
    }
    const q = val.slice(1).toLowerCase();
    const merged = [];
    const seen = new Set();
    for (const c of [...state.slashCommands, ...FALLBACK_SLASH]) {
      const name = String(c.name || '').startsWith('/') ? c.name : '/' + c.name;
      const key = name.toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      if (!q || key.slice(1).includes(q) || String(c.description || '').toLowerCase().includes(q)) {
        merged.push({ name, description: c.description || '', source: c.source || 'builtin' });
      }
    }
    state.completionItems = merged.slice(0, 10);
    if (!state.completionItems.length) {
      pop.hidden = true;
      return;
    }
    state.completionIndex = Math.max(0, Math.min(state.completionIndex, state.completionItems.length - 1));
    pop.hidden = false;
    pop.innerHTML = state.completionItems.map((it, idx) => `<button class="completion-row${idx === state.completionIndex ? ' is-active' : ''}" type="button" data-complete-idx="${idx}">
      <span class="completion-cmd">${escHtml(it.name)}</span>
      <span class="completion-desc">${escHtml(it.description)}</span>
      <span class="completion-src">${escHtml(it.source)}</span>
    </button>`).join('');
  }

  function applyCompletion(idx) {
    const it = state.completionItems[idx];
    if (!it) return;
    const ta = document.getElementById('composer-textarea');
    ta.value = it.name + ' ';
    state.completionItems = [];
    document.getElementById('completion-popover').hidden = true;
    autoGrowTextarea();
    renderComposer();
    ta.focus();
  }

  async function submitPrompt(sendNow = false) {
    const session = currentSession();
    if (!session) return;
    const ta = document.getElementById('composer-textarea');
    const raw = ta.value.trim();
    if (!raw && !state.attachments.length) return;

    const fullText = state.attachments.length
      ? `${raw ? raw + '\n\n' : ''}${state.attachments.join('\n')}`
      : raw;

    ta.value = '';
    state.attachments = [];
    state.filledOfferText = null;
    state.historyCursor = null;
    session.offer = null;
    session.status = 'working';
    session.needsMe = false;
    session.unseen = false;
    autoGrowTextarea();

    const hist = state.promptHistory.get(session.id) || [];
    if (hist[0] !== fullText) {
      hist.unshift(fullText);
      if (hist.length > 50) hist.pop();
      state.promptHistory.set(session.id, hist);
    }

    const busy = isSessionWorking(session);
    if (busy && !sendNow && String(session.queueMode || '').toLowerCase() !== 'steer') {
      const q = state.queuedPrompts.get(session.id) || [];
      q.push(fullText);
      state.queuedPrompts.set(session.id, q);
    }

    state.isNearBottom = true;
    renderThreadView(true);

    try {
      await rpc({ op: sendNow ? 'sendNow' : 'sendPrompt', id: session.id, text: fullText });
      await Promise.all([refreshSessions(), refreshTranscript(session.id)]);
    } catch (e) {
      toast(`Send failed: ${e.message}`, true);
    }
  }

  async function acceptOrSendOffer(andSend) {
    const session = currentSession();
    if (!session || !session.offer) return;
    const ta = document.getElementById('composer-textarea');
    if (andSend) {
      ta.value = session.offer.text;
      await submitPrompt(false);
    } else {
      ta.value = session.offer.text;
      state.filledOfferText = session.offer.text;
      autoGrowTextarea();
      renderComposer();
      ta.focus();
      rpc({ op: 'markOfferSeen', id: session.id, key: session.offer.key }).catch(() => {});
    }
  }

  let activePickerCleanup = null;

  function closeModelFlyout(restoreFocus) {
    const layer = document.getElementById('popover-layer');
    if (layer) layer.hidden = true;
    const btn = document.getElementById('model-picker-btn');
    if (btn) btn.classList.remove('is-open');
    if (activePickerCleanup) {
      activePickerCleanup();
      activePickerCleanup = null;
    }
    if (restoreFocus) {
      const ta = document.getElementById('composer-textarea');
      if (ta && !ta.hidden) ta.focus();
    }
  }

  function openModelFlyout(anchorEl) {
    const session = currentSession();
    if (!session) return;
    const layer = document.getElementById('popover-layer');
    if (!layer.hidden && activePickerCleanup) {
      closeModelFlyout(true);
      return;
    }

    const catalog = resolvedHarnessCatalog().filter(h => h.models.length > 0);
    if (!catalog.length) return;
    const curHarness = String(session.harness || '').toLowerCase();
    const curNormHarness = catalog.find(h => h.id === curHarness) ? curHarness : (catalog.find(h => h.models.some(m => displayModelName(m.id).toLowerCase() === displayModelName(session.model).toLowerCase()))?.id || catalog[0].id);

    const defaultEffortsFor = (hid) => (hid === 'claude' ? ['low', 'medium', 'high', 'max'] : (hid === 'agy' || hid === 'codex' || hid === 'kimi') ? ['low', 'medium', 'high', 'xhigh'] : ['low', 'medium', 'high']);
    const clampEffort = (raw, allowed) => {
      const n = normalizeEffort(raw || '');
      if (allowed.includes(n)) return n;
      if (n === 'max' && allowed.includes('xhigh')) return 'xhigh';
      if (n === 'xhigh' && allowed.includes('max')) return 'max';
      if (allowed.includes('high')) return 'high';
      return allowed[allowed.length - 1] || 'high';
    };
    const shortEffLabel = (raw) => {
      const n = normalizeEffort(raw || 'high');
      return n === 'low' ? 'Low' : n === 'medium' ? 'Med' : n === 'xhigh' ? 'XHigh' : n === 'max' ? 'Max' : 'High';
    };

    let level = 'models';
    let viewHarnessId = curNormHarness;
    let modelIdx = 0;
    let onSwitchRow = false;
    let harnessIdx = Math.max(0, catalog.findIndex(h => h.id === curNormHarness));
    let effortTouched = false;

    const getGroup = (hid) => catalog.find(h => h.id === hid) || catalog[0];
    const findInitialModelIdx = (g) => {
      const idx = g.models.findIndex(m => displayModelName(m.id).toLowerCase() === displayModelName(session.model).toLowerCase() || m.id.toLowerCase() === String(session.model || '').toLowerCase());
      return idx >= 0 ? idx : 0;
    };
    modelIdx = findInitialModelIdx(getGroup(viewHarnessId));

    const getEfforts = () => {
      const g = getGroup(viewHarnessId);
      const m = g.models[modelIdx];
      return (m && m.efforts && m.efforts.length) ? m.efforts : defaultEffortsFor(g.id);
    };
    let selectedEffort = clampEffort(session.effort || getGroup(viewHarnessId).models[modelIdx]?.defaultEffort || 'high', getEfforts());

    const selectModelIdx = (idx) => {
      const g = getGroup(viewHarnessId);
      if (!g.models.length) return;
      modelIdx = Math.max(0, Math.min(idx, g.models.length - 1));
      onSwitchRow = false;
      const m = g.models[modelIdx];
      const allowed = (m.efforts && m.efforts.length) ? m.efforts : defaultEffortsFor(g.id);
      if (effortTouched) {
        selectedEffort = clampEffort(selectedEffort, allowed);
      } else {
        const isSame = g.id === curNormHarness && (displayModelName(m.id).toLowerCase() === displayModelName(session.model).toLowerCase());
        selectedEffort = clampEffort((isSame && session.effort) ? session.effort : (m.defaultEffort || 'high'), allowed);
      }
    };

    const enterHarnesses = () => {
      level = 'harnesses';
      harnessIdx = Math.max(0, catalog.findIndex(h => h.id === viewHarnessId));
      renderPop();
    };

    const openHarnessModels = (hid) => {
      viewHarnessId = hid;
      level = 'models';
      onSwitchRow = false;
      const g = getGroup(hid);
      selectModelIdx(hid === curNormHarness ? findInitialModelIdx(g) : 0);
      renderPop();
    };

    const commitModel = async (hid, m) => {
      const allowed = (m.efforts && m.efforts.length) ? m.efforts : defaultEffortsFor(hid);
      const finalEffort = clampEffort(selectedEffort, allowed);
      const sameHarness = hid === curNormHarness;
      closeModelFlyout(true);
      if (!sameHarness) {
        await rpc({
          op: 'switchHarness',
          id: session.id,
          harness: hid,
          model: m.id,
          effort: finalEffort,
          carry_context: true,
        }).catch(err => toast(err.message, true));
        refreshSessions();
        return;
      }
      session.model = displayModelName(m.id) || m.id;
      session.effort = finalEffort;
      renderComposer();
      renderSidebar();
      await rpc({
        op: 'setModel',
        id: session.id,
        model: m.id,
        effort: finalEffort,
      }).catch(err => toast(err.message, true));
      await refreshSessions();
      if (session.viewMode === 'thread') refreshTranscript(session.id);
    };

    const rect = anchorEl ? anchorEl.getBoundingClientRect() : { left: 280, top: window.innerHeight - 64 };
    const leftPos = Math.min(window.innerWidth - 276, Math.max(8, rect.left));
    const bottomPos = Math.min(window.innerHeight - 80, Math.max(12, window.innerHeight - rect.top + 8));

    const renderPop = () => {
      const g = getGroup(viewHarnessId);
      const curModelLow = displayModelName(session.model).toLowerCase();
      let innerHtml = '';
      if (level === 'models') {
        const efforts = getEfforts();
        const clampedEff = clampEffort(selectedEffort, efforts);
        const effIdx = Math.max(0, efforts.indexOf(clampedEff));
        const pct = efforts.length > 1 ? (effIdx / (efforts.length - 1)) * 100 : 100;
        const effCls = effortClass(clampedEff);

        innerHtml = `<div class="picker-col">
          <button class="picker-header-btn" type="button" data-picker-back="1">
            <span class="picker-header-left">${catalog.length > 1 ? '<span>‹</span>' : ''}${harnessMarkSvg(g.id, 11)}<span>${escHtml(g.label)}</span></span>
            <span class="picker-kbd-mini">↑↓ · ↩</span>
          </button>
          <div class="picker-list">
            ${g.models.map((m, idx) => {
              const isCur = g.id === curNormHarness && displayModelName(m.id).toLowerCase() === curModelLow;
              const isHi = !onSwitchRow && idx === modelIdx;
              const effText = shortEffLabel(isHi ? clampedEff : (isCur && session.effort ? session.effort : (m.defaultEffort || 'high')));
              const auraCls = isHi ? `effort-aura ${effCls}` : (isCur ? `effort-aura ${effortClass(session.effort)}` : '');
              return `<button class="flyout-item${isHi ? ' is-active' : ''}" type="button" data-pick-idx="${idx}">
                <span style="display:flex;align-items:center;gap:7px;min-width:0">
                  <span style="width:11px;font-size:10px;opacity:${isCur ? 1 : 0}" class="effort-aura ${effortClass(isHi ? clampedEff : session.effort)}">✓</span>
                  <span class="${auraCls}" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-weight:${isHi || isCur ? 500 : 400}">${escHtml(displayModelName(m.id) || m.label)}</span>
                </span>
                <span style="font-size:10px;font-weight:500;color:${isHi ? 'var(--text-primary)' : 'var(--text-tertiary)'}" class="${isHi ? `effort-aura ${effCls}` : ''}">${escHtml(effText)}</span>
              </button>`;
            }).join('')}
          </div>
          ${catalog.length > 1 ? `<div class="flyout-divider"></div>
          <div style="padding:2px 4px 4px">
            <button class="flyout-item${onSwitchRow ? ' is-active' : ''}" type="button" data-open-harnesses="1">
              <span style="color:var(--text-secondary)">Switch Harness</span>
              <span style="display:flex;align-items:center;gap:6px"><span class="picker-kbd-mini">Tab</span><span style="color:var(--text-tertiary)">›</span></span>
            </button>
          </div>` : ''}
          <div class="flyout-divider"></div>
          <div class="picker-slider-wrap">
            <div class="picker-slider-hdr">
              <span class="picker-slider-title">Thinking</span>
              <span style="display:flex;align-items:center;gap:6px">
                <span class="effort-aura ${effCls}" style="font-size:11px;font-weight:600">${escHtml(shortEffLabel(clampedEff))}</span>
                <span class="picker-kbd-mini">← →</span>
              </span>
            </div>
            <div class="picker-slider-track" id="picker-effort-track">
              <div class="picker-slider-rail">
                <div class="picker-slider-fill effort-aura ${effCls}" style="width:${pct}%;background:currentColor"></div>
                ${efforts.map((e, i) => {
                  const p = efforts.length > 1 ? (i / (efforts.length - 1)) * 100 : 100;
                  return `<span class="picker-slider-stop" style="left:${p}%;background:${i <= effIdx ? 'currentColor' : 'color-mix(in srgb, var(--text-tertiary) 45%, transparent)'};color:inherit"></span>`;
                }).join('')}
                <span class="picker-slider-thumb effort-aura ${effCls}" style="left:${pct}%;background:currentColor"></span>
              </div>
            </div>
            <div class="picker-slider-labels">
              ${efforts.map((e, i) => `<button type="button" class="picker-slider-stop-btn${i === effIdx ? ` is-active effort-aura ${effCls}` : ''}" data-slider-eff="${escHtml(e)}">${escHtml(shortEffLabel(e))}</button>`).join('')}
            </div>
          </div>
        </div>`;
      } else {
        innerHtml = `<div class="picker-col">
          <button class="picker-header-btn" type="button" data-back-models="1">
            <span class="picker-header-left"><span>‹</span><span>Harnesses</span></span>
            <span class="picker-kbd-mini">← / ↩</span>
          </button>
          <div class="picker-list">
            ${catalog.map((h, idx) => {
              const isCur = h.id === curNormHarness;
              const isHi = idx === harnessIdx;
              return `<button class="flyout-item${isHi ? ' is-active' : ''}" type="button" data-pick-harness="${escHtml(h.id)}">
                <span style="display:flex;align-items:center;gap:8px">
                  ${harnessMarkSvg(h.id, 13)}
                  <span style="font-weight:${isHi || isCur ? 500 : 400}">${escHtml(h.label)}</span>
                </span>
                <span style="display:flex;align-items:center;gap:6px">
                  ${isCur ? '<span style="color:var(--accent);font-size:10px">✓</span>' : ''}
                  <span style="color:var(--text-tertiary)">›</span>
                </span>
              </button>`;
            }).join('')}
          </div>
        </div>`;
      }
      layer.innerHTML = `<div class="floating-popover" style="left:${leftPos}px;bottom:${bottomPos}px">${innerHtml}</div>`;

      const track = document.getElementById('picker-effort-track');
      if (track) {
        const applyTrackX = (clientX) => {
          const r = track.getBoundingClientRect();
          const efforts = getEfforts();
          const ratio = Math.max(0, Math.min(1, (clientX - r.left) / Math.max(1, r.width)));
          const snapped = Math.round(ratio * Math.max(1, efforts.length - 1));
          if (efforts[snapped]) {
            effortTouched = true;
            onSwitchRow = false;
            selectedEffort = efforts[snapped];
            renderPop();
          }
        };
        track.onmousedown = (ev) => {
          ev.preventDefault();
          applyTrackX(ev.clientX);
          const onMove = (mv) => applyTrackX(mv.clientX);
          const onUp = () => { window.removeEventListener('mousemove', onMove); window.removeEventListener('mouseup', onUp); };
          window.addEventListener('mousemove', onMove);
          window.addEventListener('mouseup', onUp);
        };
      }
    };

    const stepEffort = (delta) => {
      const efforts = getEfforts();
      const cur = clampEffort(selectedEffort, efforts);
      const idx = Math.max(0, efforts.indexOf(cur));
      const next = Math.max(0, Math.min(efforts.length - 1, idx + delta));
      effortTouched = true;
      onSwitchRow = false;
      selectedEffort = efforts[next];
      renderPop();
    };

    const onKeyDown = (e) => {
      const mod = e.ctrlKey || e.metaKey;
      if (mod && !e.altKey && !e.shiftKey && e.key.toLowerCase() === 'j') {
        e.preventDefault();
        e.stopPropagation();
        closeModelFlyout(true);
        return;
      }
      if (e.ctrlKey || e.metaKey || e.altKey) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        closeModelFlyout(true);
        return;
      }
      if (e.key === 'Tab') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models' && catalog.length > 1) enterHarnesses();
        else { level = 'models'; renderPop(); }
        return;
      }
      if (e.key === 'Backspace' && level === 'harnesses') {
        e.preventDefault();
        e.stopPropagation();
        level = 'models';
        renderPop();
        return;
      }
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models') {
          const count = getGroup(viewHarnessId).models.length;
          if (!onSwitchRow) {
            if (modelIdx + 1 < count) selectModelIdx(modelIdx + 1);
            else if (catalog.length > 1) onSwitchRow = true;
            else if (count) selectModelIdx(0);
          } else if (count) {
            selectModelIdx(0);
          }
        } else {
          harnessIdx = (harnessIdx + 1) % catalog.length;
        }
        renderPop();
        return;
      }
      if (e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models') {
          const count = getGroup(viewHarnessId).models.length;
          if (onSwitchRow) selectModelIdx(Math.max(0, count - 1));
          else if (modelIdx > 0) selectModelIdx(modelIdx - 1);
          else if (catalog.length > 1) onSwitchRow = true;
          else if (count) selectModelIdx(count - 1);
        } else {
          harnessIdx = (harnessIdx - 1 + catalog.length) % catalog.length;
        }
        renderPop();
        return;
      }
      if (e.key === 'ArrowLeft') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models') stepEffort(-1);
        else { level = 'models'; renderPop(); }
        return;
      }
      if (e.key === 'ArrowRight') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models') {
          if (onSwitchRow) enterHarnesses();
          else stepEffort(1);
        } else if (catalog[harnessIdx]) {
          openHarnessModels(catalog[harnessIdx].id);
        }
        return;
      }
      if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        if (level === 'models') {
          if (onSwitchRow) enterHarnesses();
          else {
            const g = getGroup(viewHarnessId);
            if (g.models[modelIdx]) commitModel(g.id, g.models[modelIdx]);
          }
        } else if (catalog[harnessIdx]) {
          openHarnessModels(catalog[harnessIdx].id);
        }
      }
    };

    window.addEventListener('keydown', onKeyDown, true);
    activePickerCleanup = () => window.removeEventListener('keydown', onKeyDown, true);

    if (anchorEl) anchorEl.classList.add('is-open');
    layer.hidden = false;
    renderPop();

    layer.onmouseover = (e) => {
      const pb = e.target.closest('[data-pick-idx]');
      if (pb) {
        const i = Number(pb.getAttribute('data-pick-idx'));
        if (onSwitchRow || i !== modelIdx) { selectModelIdx(i); renderPop(); }
        return;
      }
      if (e.target.closest('[data-open-harnesses]') && !onSwitchRow) {
        onSwitchRow = true;
        renderPop();
        return;
      }
      const hb = e.target.closest('[data-pick-harness]');
      if (hb) {
        const idx = catalog.findIndex(h => h.id === hb.getAttribute('data-pick-harness'));
        if (idx >= 0 && idx !== harnessIdx) { harnessIdx = idx; renderPop(); }
      }
    };
    layer.onclick = async (e) => {
      if (e.target === layer) { closeModelFlyout(true); return; }
      if (e.target.closest('[data-picker-back]') || e.target.closest('[data-open-harnesses]')) { enterHarnesses(); return; }
      if (e.target.closest('[data-back-models]')) { level = 'models'; renderPop(); return; }
      const hb = e.target.closest('[data-pick-harness]');
      if (hb) { openHarnessModels(hb.getAttribute('data-pick-harness')); return; }
      const sb = e.target.closest('[data-slider-eff]');
      if (sb) {
        effortTouched = true;
        onSwitchRow = false;
        selectedEffort = sb.getAttribute('data-slider-eff');
        renderPop();
        return;
      }
      const pm = e.target.closest('[data-pick-idx]');
      if (pm) {
        const g = getGroup(viewHarnessId);
        const m = g.models[Number(pm.getAttribute('data-pick-idx'))];
        if (m) await commitModel(g.id, m);
      }
    };
  }

  // =========================================================================
  // 10. Terminal Canvas Renderer & Keyboard/Scroll/Find
  // =========================================================================

  function measureTerminalCell() {
    const probe = document.createElement('span');
    probe.textContent = 'MMMMMMMMMM';
    probe.style.position = 'fixed';
    probe.style.visibility = 'hidden';
    probe.style.fontFamily = getComputedStyle(document.documentElement).getPropertyValue('--term-font');
    probe.style.fontSize = getComputedStyle(document.documentElement).getPropertyValue('--term-size');
    probe.style.lineHeight = '1.28';
    probe.style.whiteSpace = 'pre';
    document.body.appendChild(probe);
    const rect = probe.getBoundingClientRect();
    probe.remove();
    if (rect.width > 0 && rect.height > 0) {
      state.termCellW = rect.width / 10;
      state.termCellH = Math.max(14, Math.ceil(rect.height));
      document.documentElement.style.setProperty('--term-cell-h', `${state.termCellH}px`);
    }
  }

  function renderTerminalFrame(frame) {
    state.termFrame = frame;
    const view = document.getElementById('terminal-view');
    const grid = document.getElementById('terminal-grid');
    const cursorEl = document.getElementById('terminal-cursor');
    const pill = document.getElementById('terminal-scrollback-pill');

    const defBg = (!frame.defaultBg || frame.defaultBg === 0x111214) ? 0x0b0e14 : frame.defaultBg;
    view.style.background = intRgbToCss(defBg, '#0b0e14');
    grid.style.color = intRgbToCss(frame.defaultFg, '#e5e7eb');

    recomputeTermFindMatches();

    const query = state.termFindOpen ? state.termFindQuery.toLowerCase() : '';
    const activeMatch = state.termFindMatches[state.termFindIdx] || null;

    const linesHtml = (frame.lines || []).map((runs, rIdx) => {
      if (!runs || !runs.length) return `<div class="term-line"> </div>`;
      let rowHtml = '';
      let col = 0;
      for (const run of runs) {
        const txt = run.text || '';
        const fg = run.fg !== frame.defaultFg ? `color:${intRgbToCss(run.fg)};` : '';
        const bg = run.bg !== frame.defaultBg ? `background:${intRgbToCss(run.bg)};` : '';
        const cls = ['term-run'];
        if (run.flags & 1) cls.push('is-bold');
        if (run.flags & 2) cls.push('is-italic');
        if (run.flags & 4) cls.push('is-underline');
        if (run.flags & 16) cls.push('is-faint');

        if (!query) {
          rowHtml += `<span class="${cls.join(' ')}" style="${fg}${bg}">${escHtml(txt)}</span>`;
        } else {
          // Slice matches inside this run
          let inner = '';
          const lowerTxt = txt.toLowerCase();
          let pos = 0;
          while (pos < txt.length) {
            const hit = lowerTxt.indexOf(query, pos);
            if (hit === -1) {
              inner += escHtml(txt.slice(pos));
              break;
            }
            if (hit > pos) inner += escHtml(txt.slice(pos, hit));
            const isAct = activeMatch && activeMatch.row === rIdx && activeMatch.col === col + hit;
            inner += `<span class="term-find-hit${isAct ? ' is-active' : ''}">${escHtml(txt.slice(hit, hit + query.length))}</span>`;
            pos = hit + query.length;
          }
          rowHtml += `<span class="${cls.join(' ')}" style="${fg}${bg}">${inner}</span>`;
        }
        col += txt.length;
      }
      return `<div class="term-line">${rowHtml}</div>`;
    }).join('');

    grid.innerHTML = linesHtml;

    const isScrolledBack = frame.scrollTotal > frame.scrollLen && (frame.scrollOffset + frame.scrollLen) < frame.scrollTotal;
    if (isScrolledBack) {
      const above = Math.max(0, frame.scrollTotal - (frame.scrollOffset + frame.scrollLen));
      pill.hidden = false;
      pill.textContent = `↑ ${above} lines in scrollback · Jump to bottom`;
    } else {
      pill.hidden = true;
    }

    if (frame.cursorVisible && !isScrolledBack) {
      cursorEl.hidden = false;
      const cx = 10 + frame.cursorCol * state.termCellW;
      const cy = 8 + frame.cursorRow * state.termCellH;
      cursorEl.style.left = `${cx}px`;
      if (frame.cursorShape === 2) {
        cursorEl.style.top = `${cy + state.termCellH - 2}px`;
        cursorEl.style.width = `${state.termCellW}px`;
        cursorEl.style.height = '2px';
      } else if (frame.cursorShape === 1) {
        cursorEl.style.top = `${cy}px`;
        cursorEl.style.width = `${state.termCellW}px`;
        cursorEl.style.height = `${state.termCellH}px`;
        cursorEl.style.opacity = '0.45';
      } else {
        cursorEl.style.top = `${cy}px`;
        cursorEl.style.width = '2px';
        cursorEl.style.height = `${state.termCellH}px`;
        cursorEl.style.opacity = '0.9';
      }
    } else {
      cursorEl.hidden = true;
    }
  }

  function recomputeTermFindMatches() {
    const q = state.termFindQuery.toLowerCase();
    const countEl = document.getElementById('term-find-count');
    if (!q || !state.termFrame || !state.termFrame.lines) {
      state.termFindMatches = [];
      state.termFindIdx = 0;
      countEl.textContent = '0/0';
      return;
    }
    const matches = [];
    state.termFrame.lines.forEach((runs, rIdx) => {
      const line = (runs || []).map(r => r.text || '').join('').toLowerCase();
      let pos = 0;
      while (pos < line.length) {
        const hit = line.indexOf(q, pos);
        if (hit === -1) break;
        matches.push({ row: rIdx, col: hit });
        pos = hit + q.length;
      }
    });
    state.termFindMatches = matches;
    if (state.termFindIdx >= matches.length) state.termFindIdx = 0;
    countEl.textContent = matches.length ? `${state.termFindIdx + 1}/${matches.length}` : '0/0';
  }

  function syncTerminalSize() {
    const session = currentSession();
    if (!session || session.viewMode === 'thread') return;
    const vp = document.getElementById('terminal-viewport');
    const rect = vp.getBoundingClientRect();
    if (rect.width < 40 || rect.height < 40) return;
    const cols = Math.max(20, Math.min(300, Math.floor((rect.width - 20) / state.termCellW)));
    const rows = Math.max(6, Math.min(120, Math.floor((rect.height - 16) / state.termCellH)));
    if (cols !== state.termLastGrid.cols || rows !== state.termLastGrid.rows) {
      state.termLastGrid = { cols, rows };
      rpc({ op: 'resize', id: session.id, cols, rows }).catch(() => {});
    }
  }

  function encodeTerminalKey(e) {
    const appCursor = state.termFrame ? state.termFrame.appCursorKeys : false;
    if (e.ctrlKey && !e.metaKey && !e.altKey) {
      if (e.key === ' ') return '\x00';
      if (e.key.length === 1) {
        const code = e.key.toLowerCase().charCodeAt(0);
        if (code >= 97 && code <= 122) return String.fromCharCode(code - 96);
        if (e.key === '[') return '\x1b';
        if (e.key === '\\') return '\x1c';
        if (e.key === ']') return '\x1d';
      }
    }
    switch (e.key) {
      case 'Enter': return '\r';
      case 'Backspace': return e.altKey ? '\x1b\x7f' : '\x7f';
      case 'Delete': return '\x1b[3~';
      case 'Tab': return e.shiftKey ? '\x1b[Z' : '\t';
      case 'Escape': return '\x1b';
      case 'Home': return appCursor ? '\x1bOH' : '\x1b[H';
      case 'End': return appCursor ? '\x1bOF' : '\x1b[F';
      case 'PageUp': return '\x1b[5~';
      case 'PageDown': return '\x1b[6~';
      case 'ArrowLeft': return e.altKey ? '\x1bb' : (appCursor ? '\x1bOD' : '\x1b[D');
      case 'ArrowRight': return e.altKey ? '\x1bf' : (appCursor ? '\x1bOC' : '\x1b[C');
      case 'ArrowUp': return appCursor ? '\x1bOA' : '\x1b[A';
      case 'ArrowDown': return appCursor ? '\x1bOB' : '\x1b[B';
      default:
        if (!e.metaKey && !e.ctrlKey && e.key.length === 1) return e.key;
        return null;
    }
  }

  // =========================================================================
  // 11. Polling Engine
  // =========================================================================

  let pollingBusy = false;
  async function refreshSessions() {
    if (pollingBusy) return;
    pollingBusy = true;
    try {
      const resp = await apiGet('/api/sessions');
      state.sessions = resp.sessions || [];
      state.categories = resp.categories || [];
      state.closedCount = resp.closed_count || resp.closedCount || 0;

      if (!state.selectedSessionId || !state.sessions.some(s => s.id === state.selectedSessionId)) {
        const preferred = resp.focused_id || resp.focusedId;
        const pick = (preferred && state.sessions.find(s => s.id === preferred))
          || state.sessions.find(s => s.viewMode === 'thread' && s.conversationPath && s.offer && s.needsMe)
          || state.sessions.find(s => s.viewMode === 'thread' && s.conversationPath && s.needsMe)
          || state.sessions.find(s => s.viewMode === 'thread' && s.conversationPath)
          || state.sessions[0];
        if (pick) selectSession(pick.id, false);
        else state.selectedSessionId = null;
      }

      // Prune optimistic queued prompts if a prompt was echoed into transcript or agent went idle
      for (const s of state.sessions) {
        if (!isSessionWorking(s)) state.queuedPrompts.delete(s.id);
      }

      renderSidebar();
      renderThreadView(false);
    } catch (_) {
      // Quietly retry on next tick unless 401 prompted
    } finally {
      pollingBusy = false;
    }
  }

  async function refreshTranscript(id) {
    if (!id) return;
    try {
      const resp = await apiGet(`/api/transcript/${encodeURIComponent(id)}`);
      state.transcriptCache.set(id, resp);
      if (state.selectedSessionId === id) {
        renderThreadView(false);
      }
    } catch (_) {}
  }

  let renderBusy = false;
  async function refreshRender(id) {
    if (!id || renderBusy) return;
    renderBusy = true;
    try {
      const resp = await apiGet(`/api/render/${encodeURIComponent(id)}?since=${state.termRevision}`);
      if (state.selectedSessionId === id && !resp.unchanged && resp.frame) {
        state.termRevision = resp.revision || 0;
        renderTerminalFrame(resp.frame);
      }
    } catch (_) {
    } finally {
      renderBusy = false;
    }
  }

  async function refreshSlashForSession(session) {
    if (!session) return;
    try {
      const qs = `harness=${encodeURIComponent(session.harness || '')}&cwd=${encodeURIComponent(session.cwd || '')}`;
      const resp = await apiGet(`/api/slash?${qs}`);
      state.slashCommands = resp.commands || [];
    } catch (_) {
      state.slashCommands = [];
    }
  }

  function selectSession(id, focusOnServer = true) {
    if (state.selectedSessionId === id) return;
    state.selectedSessionId = id;
    state.lastThreadSig = '';
    state.termRevision = 0;
    state.termFrame = null;
    state.isNearBottom = true;
    state.expandedLiveWork = false;
    state.expandedRunningTasks = false;
    const s = currentSession();
    if (s) {
      s.unseen = false;
      s.needsMe = false;
    }
    renderSidebar();
    renderThreadView(true);
    if (s) {
      if (focusOnServer) rpc({ op: 'focusAgent', id: s.id }).catch(() => {});
      refreshSlashForSession(s);
      if (s.viewMode === 'thread') {
        refreshTranscript(s.id);
        document.getElementById('composer-textarea')?.focus();
      } else {
        syncTerminalSize();
        refreshRender(s.id);
      }
    }
  }

  async function toggleViewMode(targetSession = null) {
    const s = targetSession || currentSession();
    if (!s) return;
    const nextMode = s.viewMode === 'thread' ? 'terminal' : 'thread';
    s.viewMode = nextMode;
    renderThreadView(true);
    try {
      await rpc({ op: 'setViewMode', id: s.id, mode: nextMode });
      if (nextMode === 'thread') {
        await refreshTranscript(s.id);
        document.getElementById('composer-textarea').focus();
      } else {
        state.termRevision = 0;
        syncTerminalSize();
        await refreshRender(s.id);
        document.getElementById('terminal-viewport').focus();
      }
    } catch (e) {
      toast(e.message, true);
    }
  }

  // =========================================================================
  // 12. Modals (Search, Resume, New Agent Wizard, Settings, Palette, Usage, Tools, Attention)
  // =========================================================================

  function closeModal() {
    state.activeModal = null;
    state.authModalOpen = false;
    document.getElementById('modal-backdrop').hidden = true;
    document.getElementById('modal-host').innerHTML = '';
  }

  function openModalShell({ width = 620, height = null, headerHtml, bodyHtml, footerHtml }) {
    const backdrop = document.getElementById('modal-backdrop');
    const host = document.getElementById('modal-host');
    host.style.width = typeof width === 'number' ? `${width}px` : width;
    host.style.height = height ? (typeof height === 'number' ? `${height}px` : height) : 'auto';
    host.innerHTML = `
      <div class="modal-header">
        <div class="modal-title">${headerHtml}</div>
        <button class="modal-close-btn" type="button" data-close-modal="1" aria-label="Close">✕</button>
      </div>
      <div class="modal-body">${bodyHtml}</div>
      ${footerHtml ? `<div class="modal-footer">${footerHtml}</div>` : ''}
    `;
    backdrop.hidden = false;
    host.querySelector('[data-close-modal]').onclick = closeModal;
  }

  function openTokenPromptModal() {
    state.authModalOpen = true;
    state.activeModal = 'auth';
    openModalShell({
      width: 420,
      headerHtml: 'Gateway Token Required',
      bodyHtml: `<p style="margin:0 0 10px;font-size:13px;color:var(--text-secondary)">This Lapis gateway requires a Bearer token.</p>
        <input id="auth-tok-input" class="text-input" type="password" placeholder="Paste gateway token…" value="${escHtml(gatewayToken)}">`,
      footerHtml: `<span>Stored locally in browser</span>
        <button id="auth-tok-save" class="primary-pill-btn" type="button">Connect</button>`,
    });
    const inp = document.getElementById('auth-tok-input');
    inp.focus();
    const submit = () => {
      gatewayToken = inp.value.trim();
      localStorage.setItem('lapis_gateway_token', gatewayToken);
      closeModal();
      bootstrap();
    };
    document.getElementById('auth-tok-save').onclick = submit;
    inp.onkeydown = (e) => { if (e.key === 'Enter') submit(); };
  }

  function parseLineRange(spec) {
    const clean = String(spec || '').trim().replace(/^#/, '');
    const m = clean.match(/^L?(\d+)(?:-L?(\d+))?$/i);
    if (!m) return { start: 0, end: 0 };
    const start = parseInt(m[1], 10);
    const end = m[2] ? parseInt(m[2], 10) : start;
    return { start, end: Math.max(start, end) };
  }

  async function openFileViewerModal(filePath, lineSpec = '') {
    const targetPath = String(filePath || '').trim();
    if (!targetPath) return;
    const ext = fileExtension(targetPath);
    if (MEDIA_EXTS.image.has(ext)) {
      openLightbox(mediaUrl(targetPath));
      return;
    }

    state.activeModal = 'file';
    const fileName = targetPath.split('/').pop() || targetPath;
    openModalShell({
      width: 820,
      height: 620,
      headerHtml: `<span style="display:flex;align-items:center;gap:8px;min-width:0">
        <span>${escHtml(fileName)}${lineSpec ? `:${escHtml(lineSpec.replace(/^L/i, ''))}` : ''}</span>
        <span style="font-size:11px;font-weight:400;color:var(--text-tertiary);overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escHtml(shortenPath(targetPath))}</span>
      </span>`,
      bodyHtml: '<div style="padding:36px;text-align:center;color:var(--text-secondary)">Loading file…</div>',
      footerHtml: `<span id="fv-meta"></span>
        <div style="display:flex;gap:8px">
          <button id="fv-copy-path" class="ghost-pill-btn" type="button">Copy Path</button>
          <button id="fv-copy-content" class="ghost-pill-btn" type="button" hidden>Copy Content</button>
        </div>`,
    });

    document.getElementById('fv-copy-path').onclick = () => {
      copyText(targetPath);
      toast('Path copied');
    };

    try {
      let url = `/api/file?path=${encodeURIComponent(targetPath)}`;
      if (gatewayToken) url += `&token=${encodeURIComponent(gatewayToken)}`;
      const data = await apiGet(url);
      const bodyEl = document.querySelector('#modal-host .modal-body');
      const metaEl = document.getElementById('fv-meta');
      if (metaEl) {
        const kb = data.size < 1024 ? `${data.size} B` : `${(data.size / 1024).toFixed(1)} KB`;
        metaEl.textContent = data.lineCount ? `${data.lineCount} lines · ${kb}${data.truncated ? ' (truncated)' : ''}` : kb;
      }

      if (data.isMedia) {
        const mUrl = mediaUrl(data.path || targetPath);
        if (MEDIA_EXTS.audio.has(data.ext)) {
          bodyEl.innerHTML = `<div style="padding:20px 0"><audio controls autoplay style="width:100%" src="${escHtml(mUrl)}"></audio></div>`;
        } else if (MEDIA_EXTS.video.has(data.ext)) {
          bodyEl.innerHTML = `<video controls style="width:100%;max-height:460px;border-radius:6px" src="${escHtml(mUrl)}"></video>`;
        } else if (data.ext === 'pdf') {
          bodyEl.innerHTML = `<iframe src="${escHtml(mUrl)}" style="width:100%;height:460px;border:none;border-radius:6px;background:#fff"></iframe>`;
        } else {
          bodyEl.innerHTML = `<img src="${escHtml(mUrl)}" style="max-width:100%;max-height:460px;display:block;margin:0 auto;border-radius:6px">`;
        }
        return;
      }

      if (data.isBinary) {
        bodyEl.innerHTML = renderFaultBarHtml('Binary file', `${fileName} (${data.size} bytes) cannot be previewed as text.`);
        return;
      }

      const content = data.content || '';
      const copyBtn = document.getElementById('fv-copy-content');
      if (copyBtn) {
        copyBtn.hidden = false;
        copyBtn.onclick = () => {
          copyText(content);
          toast('File contents copied');
        };
      }

      const range = parseLineRange(lineSpec);
      const lines = content.split('\n');
      const highlighted = highlightCodeHtml(content, data.ext).split('\n');
      bodyEl.innerHTML = `<div class="file-viewer-wrap" id="fv-scroll">
        ${lines.map((_, idx) => {
          const ln = idx + 1;
          const isHit = range.start > 0 && ln >= range.start && ln <= range.end;
          return `<div class="file-viewer-line${isHit ? ' is-highlight' : ''}" data-ln="${ln}"><span class="file-viewer-ln">${ln}</span><span class="file-viewer-code">${highlighted[idx] || ' '}</span></div>`;
        }).join('')}
      </div>`;

      if (range.start > 0) {
        const hitEl = document.querySelector(`#fv-scroll [data-ln="${range.start}"]`);
        if (hitEl) hitEl.scrollIntoView({ block: 'center' });
      }
    } catch (e) {
      const bodyEl = document.querySelector('#modal-host .modal-body');
      if (bodyEl) bodyEl.innerHTML = renderFaultBarHtml('Cannot open file', e.message);
    }
  }

  function openLightbox(src) {
    state.activeModal = 'lightbox';
    const backdrop = document.getElementById('modal-backdrop');
    const host = document.getElementById('modal-host');
    host.style.width = 'auto';
    host.style.height = 'auto';
    host.innerHTML = `<div style="position:relative;background:#000;max-width:90vw;max-height:88vh;display:flex;align-items:center;justify-content:center;">
      <img src="${escHtml(src)}" style="max-width:90vw;max-height:85vh;object-fit:contain;display:block;">
      <button class="modal-close-btn" type="button" data-close-modal="1" style="position:absolute;top:10px;right:10px;">✕</button>
    </div>`;
    backdrop.hidden = false;
    host.querySelector('[data-close-modal]').onclick = closeModal;
  }

  // --- Ctrl+K: Search Agents ---
  async function openSearchModal() {
    state.activeModal = 'search';
    let hits = [];
    let selIdx = 0;

    openModalShell({
      width: 640,
      height: 480,
      headerHtml: `<span>Search Agents &amp; Transcripts</span>`,
      bodyHtml: `<div class="modal-search-box">
          <input id="search-modal-input" type="text" placeholder="Search titles, folders, categories, terminal &amp; transcript output…">
        </div>
        <div id="search-modal-list"></div>`,
      footerHtml: `<span>↑↓ Navigate · ↵ Jump · Esc Close</span><span id="search-modal-count">0 matches</span>`,
    });

    const inp = document.getElementById('search-modal-input');
    const listEl = document.getElementById('search-modal-list');
    const cntEl = document.getElementById('search-modal-count');
    inp.focus();

    const renderHits = () => {
      cntEl.textContent = `${hits.length} ${hits.length === 1 ? 'match' : 'matches'}`;
      if (!hits.length) {
        listEl.innerHTML = `<div style="padding:36px;text-align:center;color:var(--text-tertiary);font-size:13px">No matching sessions or transcripts</div>`;
        return;
      }
      listEl.innerHTML = hits.map((h, i) => `<button class="modal-list-row${i === selIdx ? ' is-active' : ''}" type="button" data-hit-idx="${i}">
        <span style="color:${i === selIdx ? 'var(--accent)' : 'var(--text-secondary)'}">${harnessMarkSvg(h.harness, 15)}</span>
        <div style="flex:1;min-width:0">
          <div style="display:flex;align-items:center;gap:8px">
            <span style="font-size:13px;font-weight:600">${escHtml(h.title)}</span>
            <span style="font-family:var(--code-font);font-size:11px;color:var(--text-secondary)">${escHtml(h.category)} · ${escHtml(shortenPath(h.cwd))}</span>
          </div>
          ${h.snippet ? `<div style="font-size:11.5px;color:var(--text-secondary);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:2px">${escHtml(h.snippet)}</div>` : ''}
        </div>
        ${h.matchSource ? `<span class="pill-badge">${escHtml(h.matchSource)}</span>` : ''}
      </button>`).join('');
    };

    const runSearch = async (q) => {
      try {
        const res = await apiGet(`/api/search?q=${encodeURIComponent(q)}`);
        hits = res.hits || [];
        selIdx = 0;
        renderHits();
      } catch (_) {}
    };

    runSearch('');
    let timer = null;
    inp.oninput = () => {
      clearTimeout(timer);
      timer = setTimeout(() => runSearch(inp.value), 120);
    };
    inp.onkeydown = (e) => {
      if (e.key === 'ArrowDown') { e.preventDefault(); if (hits.length) { selIdx = (selIdx + 1) % hits.length; renderHits(); } }
      else if (e.key === 'ArrowUp') { e.preventDefault(); if (hits.length) { selIdx = (selIdx - 1 + hits.length) % hits.length; renderHits(); } }
      else if (e.key === 'Enter' && hits[selIdx]) {
        const sid = hits[selIdx].sessionId;
        closeModal();
        selectSession(sid);
      }
    };
    listEl.onclick = (e) => {
      const btn = e.target.closest('[data-hit-idx]');
      if (!btn) return;
      const hit = hits[Number(btn.getAttribute('data-hit-idx'))];
      if (hit) { closeModal(); selectSession(hit.sessionId); }
    };
  }

  // --- Ctrl+O: Resume Conversation ---
  async function openResumeModal() {
    state.activeModal = 'resume';
    let items = [];
    let selIdx = 0;

    openModalShell({
      width: 680,
      height: 520,
      headerHtml: `<span>Resume a Conversation</span>`,
      bodyHtml: `<div class="modal-search-box">
          <input id="resume-modal-input" type="text" placeholder="Filter by title, folder, or CLI…">
        </div>
        <div id="resume-modal-list"></div>`,
      footerHtml: `<span>↑↓ Navigate · ↵ Resume · Esc Close</span><span id="resume-modal-count">0 conversations</span>`,
    });

    const inp = document.getElementById('resume-modal-input');
    const listEl = document.getElementById('resume-modal-list');
    const cntEl = document.getElementById('resume-modal-count');
    inp.focus();

    const renderList = () => {
      cntEl.textContent = `${items.length} conversations`;
      if (!items.length) {
        listEl.innerHTML = `<div style="padding:36px;text-align:center;color:var(--text-tertiary);font-size:13px">No matching conversations</div>`;
        return;
      }
      listEl.innerHTML = items.map((c, i) => `<button class="modal-list-row${i === selIdx ? ' is-active' : ''}" type="button" data-conv-idx="${i}">
        <span style="color:${i === selIdx ? 'var(--accent)' : 'var(--text-secondary)'}">${harnessMarkSvg(c.harness, 16)}</span>
        <div style="flex:1;min-width:0">
          <div style="font-size:13px;font-weight:500;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${escHtml(c.title || shortenPath(c.cwd))}</div>
          <div style="font-family:var(--code-font);font-size:11px;color:var(--text-secondary);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${escHtml(shortenPath(c.cwd))}</div>
        </div>
        ${c.model ? `<span class="pill-badge">${escHtml(displayModelName(c.model))}</span>` : ''}
        <span style="font-family:var(--code-font);font-size:11px;color:var(--text-tertiary);width:54px;text-align:right">${escHtml(relativeTime(c.updatedAtMs))}</span>
      </button>`).join('');
    };

    const resumeItem = async (conv) => {
      closeModal();
      try {
        const res = await rpc({
          op: 'resumeConversation',
          harness: conv.harness,
          conversation_id: conv.id,
          conversation_path: conv.path,
          cwd: conv.cwd,
          title: conv.title,
          category: currentSession() ? currentSession().category : null,
        });
        await refreshSessions();
        if (res.session && res.session.id) selectSession(res.session.id);
      } catch (e) {
        toast(`Resume failed: ${e.message}`, true);
      }
    };

    const loadConvs = async (q) => {
      try {
        const res = await apiGet(`/api/conversations?q=${encodeURIComponent(q)}`);
        items = res.items || [];
        if (res.hot_folders) state.hotFolders = res.hot_folders;
        selIdx = 0;
        renderList();
      } catch (_) {}
    };

    loadConvs('');
    let timer = null;
    inp.oninput = () => { clearTimeout(timer); timer = setTimeout(() => loadConvs(inp.value), 120); };
    inp.onkeydown = (e) => {
      if (e.key === 'ArrowDown') { e.preventDefault(); if (items.length) { selIdx = (selIdx + 1) % items.length; renderList(); } }
      else if (e.key === 'ArrowUp') { e.preventDefault(); if (items.length) { selIdx = (selIdx - 1 + items.length) % items.length; renderList(); } }
      else if (e.key === 'Enter' && items[selIdx]) resumeItem(items[selIdx]);
    };
    listEl.onclick = (e) => {
      const btn = e.target.closest('[data-conv-idx]');
      if (btn) resumeItem(items[Number(btn.getAttribute('data-conv-idx'))]);
    };
  }

  // --- Ctrl+T: 2-Phase New Agent Wizard ---
  async function openNewAgentWizard(defaultCategory = null) {
    state.activeModal = 'wizard';
    if (!state.harnesses.length) {
      await apiGet('/api/harnesses').then(r => {
        state.harnesses = r.harnesses || [];
        state.sshHosts = r.ssh_hosts || r.sshHosts || [];
      }).catch(() => {});
    }
    if (!state.hotFolders.length) {
      await apiGet('/api/conversations?q=').then(r => {
        state.hotFolders = r.hot_folders || r.hotFolders || [];
      }).catch(() => {});
    }

    const catalogMap = new Map(resolvedHarnessCatalog().map(h => [h.id, h]));
    const choices = CANONICAL_HARNESSES.map(c => catalogMap.get(c.id) || { id: c.id, label: c.label, installed: true, models: [], modes: [] });

    let phase = 0;
    let machine = '';
    let harnessId = state.config.defaultHarness || 'agy';
    let modelId = '';
    let effort = 'high';
    let mode = state.config.defaultMode || 'full';
    let directory = state.config.defaultFolder || (currentSession() ? currentSession().cwd : '~');
    let title = '';
    let category = defaultCategory || (currentSession() ? currentSession().category : (state.categories[0] ? state.categories[0].name : 'general'));

    const syncDefaultsForHarness = () => {
      const h = choices.find(c => c.id === harnessId) || choices[0];
      const firstM = h.models[0];
      modelId = firstM ? firstM.id : '';
      effort = firstM ? (firstM.defaultEffort || 'high') : 'high';
    };
    syncDefaultsForHarness();

    const renderWizard = () => {
      const activeH = choices.find(c => c.id === harnessId) || choices[0];
      const machines = [''].concat(state.sshHosts || []);

      if (phase === 0) {
        openModalShell({
          width: 500,
          height: 440,
          headerHtml: `<span>New Agent</span>`,
          bodyHtml: `
            <span class="field-label" style="margin-top:0">Machine</span>
            <div class="chip-flow" style="margin-bottom:12px">
              ${machines.map(m => `<button class="chip-btn${machine === m ? ' is-active' : ''}" type="button" data-wiz-machine="${escHtml(m)}">${escHtml(m || 'MacBook (Local)')}</button>`).join('')}
            </div>
            <span class="field-label">Harness</span>
            <div style="display:flex;flex-direction:column;gap:3px">
              ${choices.map(c => `<button class="modal-list-row${harnessId === c.id ? ' is-active' : ''}" type="button" data-wiz-harness="${escHtml(c.id)}">
                <span>${harnessMarkSvg(c.id, 16)}</span>
                <span style="flex:1;font-size:13px;font-weight:500">${escHtml(c.label)}</span>
                ${!c.installed ? `<span class="pill-badge">not found</span>` : `<span style="color:var(--text-tertiary)">›</span>`}
              </button>`).join('')}
            </div>`,
          footerHtml: `<span>Select machine &amp; harness</span><button class="ghost-pill-btn" type="button" data-close-modal="1">Cancel</button>`,
        });

        const host = document.getElementById('modal-host');
        host.querySelectorAll('[data-wiz-machine]').forEach(b => {
          b.onclick = () => { machine = b.getAttribute('data-wiz-machine'); renderWizard(); };
        });
        host.querySelectorAll('[data-wiz-harness]').forEach(b => {
          b.onclick = () => {
            harnessId = b.getAttribute('data-wiz-harness');
            syncDefaultsForHarness();
            phase = 1;
            renderWizard();
          };
        });
      } else {
        const models = activeH.models || [];
        const selM = models.find(m => m.id === modelId);
        const efforts = (selM && selM.efforts && selM.efforts.length) ? selM.efforts : ['low', 'medium', 'high', 'xhigh', 'max'];
        const modes = ['edits', 'auto', 'plan', 'full-access'];
        const cats = state.categories.length ? state.categories.map(c => c.name) : ['general'];

        openModalShell({
          width: 520,
          height: 500,
          headerHtml: `<button id="wiz-back" class="ghost-pill-btn" type="button" style="padding:3px 8px">‹ Back</button>
            ${harnessMarkSvg(activeH.id, 15)}
            <span>${escHtml(activeH.label)}</span>
            <span class="pill-badge">${escHtml(machine || 'This Mac')}</span>`,
          bodyHtml: `
            ${models.length ? `<span class="field-label" style="margin-top:0">Model</span>
              <div class="chip-flow">${models.map(m => `<button class="chip-btn${modelId === m.id ? ' is-active' : ''}" type="button" data-wiz-model="${escHtml(m.id)}">${escHtml(displayModelName(m.id) || m.label)}</button>`).join('')}</div>
              <span class="field-label">Thinking Effort</span>
              <div class="chip-flow">${efforts.map(ef => `<button class="chip-btn${effort === ef ? ' is-active' : ''}" type="button" data-wiz-eff="${escHtml(ef)}">${escHtml(ef)}</button>`).join('')}</div>` : ''}
            ${harnessId !== 'shell' ? `<span class="field-label">Approval Mode</span>
              <div class="chip-flow">${modes.map(md => `<button class="chip-btn${mode === md ? ' is-active' : ''}" type="button" data-wiz-mode="${escHtml(md)}">${escHtml(md)}</button>`).join('')}</div>` : ''}
            <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:6px">
              <div>
                <span class="field-label">Category</span>
                <select id="wiz-cat" class="select-input">${cats.map(c => `<option value="${escHtml(c)}" ${c === category ? 'selected' : ''}>${escHtml(c)}</option>`).join('')}</select>
              </div>
              <div>
                <span class="field-label">Title (optional)</span>
                <input id="wiz-title" class="text-input" type="text" placeholder="Auto from folder" value="${escHtml(title)}">
              </div>
            </div>
            <span class="field-label">Directory</span>
            <input id="wiz-dir" class="text-input" type="text" placeholder="~/dev/..." value="${escHtml(directory)}">
            ${state.hotFolders.length ? `<div class="chip-flow" style="margin-top:8px">${state.hotFolders.slice(0, 6).map(f => `<button class="chip-btn" type="button" data-wiz-dir="${escHtml(f)}">${escHtml(shortenPath(f))}</button>`).join('')}</div>` : ''}
          `,
          footerHtml: `<button class="ghost-pill-btn" type="button" data-close-modal="1">Cancel</button>
            <button id="wiz-start" class="primary-pill-btn" type="button">Start</button>`,
        });

        const host = document.getElementById('modal-host');
        document.getElementById('wiz-back').onclick = () => { phase = 0; renderWizard(); };
        host.querySelectorAll('[data-wiz-model]').forEach(b => {
          b.onclick = () => { modelId = b.getAttribute('data-wiz-model'); renderWizard(); };
        });
        host.querySelectorAll('[data-wiz-eff]').forEach(b => {
          b.onclick = () => { effort = b.getAttribute('data-wiz-eff'); renderWizard(); };
        });
        host.querySelectorAll('[data-wiz-mode]').forEach(b => {
          b.onclick = () => { mode = b.getAttribute('data-wiz-mode'); renderWizard(); };
        });
        host.querySelectorAll('[data-wiz-dir]').forEach(b => {
          b.onclick = () => { directory = b.getAttribute('data-wiz-dir'); document.getElementById('wiz-dir').value = directory; };
        });
        document.getElementById('wiz-cat').onchange = (e) => { category = e.target.value; };
        document.getElementById('wiz-title').oninput = (e) => { title = e.target.value; };
        document.getElementById('wiz-dir').oninput = (e) => { directory = e.target.value; };

        document.getElementById('wiz-start').onclick = async () => {
          closeModal();
          try {
            const resp = await rpc({
              op: 'spawn',
              title: title.trim() || null,
              category: category || null,
              harness: harnessId,
              program: null,
              args: null,
              cwd: directory.trim() || null,
              cols: null,
              rows: null,
              model: modelId || null,
              effort: effort || null,
              conversation_path: null,
              remote_host: machine || null,
              mode: harnessId === 'shell' ? null : mode,
            });
            await refreshSessions();
            if (resp.session && resp.session.id) selectSession(resp.session.id);
          } catch (e) {
            toast(`Failed to spawn: ${e.message}`, true);
          }
        };
      }
    };
    renderWizard();
  }

  // --- Ctrl+,: 7-Section Searchable Settings Modal ---
  function openSettingsModal() {
    state.activeModal = 'settings';
    const sections = [
      { id: 'general', title: 'General' },
      { id: 'appearance', title: 'Appearance' },
      { id: 'reading', title: 'Reading view' },
      { id: 'terminal', title: 'Terminal' },
      { id: 'agents', title: 'New agents' },
      { id: 'keys', title: 'Keys' },
      { id: 'advanced', title: 'Advanced' },
    ];
    let activeSec = 'appearance';
    let query = '';

    const backdrop = document.getElementById('modal-backdrop');
    const host = document.getElementById('modal-host');
    host.style.width = '740px';
    host.style.height = '560px';
    backdrop.hidden = false;

    const renderSettings = () => {
      const cfg = state.config;
      const q = query.trim().toLowerCase();
      const showRow = (sec, kw) => q ? (`${sec} ${kw}`).toLowerCase().includes(q) : activeSec === sec;
      const toggleRow = (sec, kw, key, label, detail) => {
        if (!showRow(sec, kw)) return '';
        return `<div class="setting-card"><div class="setting-row">
          <div><div class="setting-label">${label}</div><div class="setting-detail">${detail}</div></div>
          <input type="checkbox" data-cfg-bool="${key}" ${cfg[key] ? 'checked' : ''} style="width:18px;height:18px;accent-color:var(--accent);cursor:pointer;">
        </div></div>`;
      };

      const bodyRows = [
        // General
        showRow('general', 'finish chime sound') ? `<div class="setting-card"><div class="setting-row">
          <div><div class="setting-label">Finish chime</div><div class="setting-detail">Play a subtle tone when an agent finishes a turn.</div></div>
          <div style="display:flex;align-items:center;gap:10px">
            <button class="ghost-pill-btn" type="button" data-chime="finished">Play</button>
            <input type="checkbox" data-cfg-bool="finishSound" ${cfg.finishSound ? 'checked' : ''} style="width:18px;height:18px;accent-color:var(--accent)">
          </div></div></div>` : '',
        showRow('general', 'alert sound attention') ? `<div class="setting-card"><div class="setting-row">
          <div><div class="setting-label">Alert sound</div><div class="setting-detail">Play an alert when an agent asks for attention.</div></div>
          <div style="display:flex;align-items:center;gap:10px">
            <button class="ghost-pill-btn" type="button" data-chime="needs">Play</button>
            <input type="checkbox" data-cfg-bool="alertSound" ${cfg.alertSound ? 'checked' : ''} style="width:18px;height:18px;accent-color:var(--accent)">
          </div></div></div>` : '',
        toggleRow('general', 'notify background', 'notify', 'Background notify', 'Deliver a notification when in the background.'),
        toggleRow('general', 'keep awake', 'keepAwake', 'Keep Mac awake', 'Prevent idle sleep while active agents run.'),
        toggleRow('general', 'show sidebar rail', 'sidebarVisible', 'Show sidebar', 'Display the category and session rail on the left.'),
        toggleRow('general', 'show bottom previews', 'previewsVisible', 'Show bottom previews', 'Show live mini session cards below the stage.'),
        toggleRow('general', 'guess next prompt offer tab', 'guessNextPrompt', 'Guess next prompt', 'Offer an inline Tab suggestion in the composer.'),

        // Appearance
        showRow('appearance', 'appearance system dark light') ? `<div class="setting-card"><div class="setting-row">
          <div><div class="setting-label">Appearance</div><div class="setting-detail">Light, dark, or match system appearance.</div></div>
          <div class="seg-group">
            ${['system', 'dark', 'light'].map(v => `<button class="seg-btn${cfg.appearance === v ? ' is-active' : ''}" type="button" data-cfg-app="${v}">${v[0].toUpperCase() + v.slice(1)}</button>`).join('')}
          </div>
        </div></div>` : '',
        showRow('appearance', 'window theme lapis graphite daylight solarized amber contrast oled rust') ? `<div class="setting-card">
          <div class="setting-label">Window theme</div><div class="setting-detail">Sidebar, chrome surfaces, borders, and focus accents.</div>
          <div class="theme-swatch-grid">
            ${WINDOW_THEMES.map(w => `<button class="theme-swatch-btn${cfg.windowTheme === w.id ? ' is-active' : ''}" type="button" data-cfg-win="${w.id}">
              <div class="theme-swatch-bar"><span style="flex:1;background:${w.panel}"></span><span style="flex:2;background:${w.stage}"></span><span style="width:14px;background:${w.accent}"></span></div>
              <span style="font-size:12px;font-weight:500">${escHtml(w.label)}</span>
            </button>`).join('')}
          </div>
        </div>` : '',
        showRow('appearance', 'density comfortable compact minimal') ? `<div class="setting-card"><div class="setting-row">
          <div><div class="setting-label">Density</div><div class="setting-detail">Adjust spacing in the sidebar and chrome.</div></div>
          <div class="seg-group">
            ${['comfortable', 'compact', 'minimal'].map(v => `<button class="seg-btn${cfg.density === v ? ' is-active' : ''}" type="button" data-cfg-str="density:${v}">${v[0].toUpperCase() + v.slice(1)}</button>`).join('')}
          </div>
        </div></div>` : '',

        // Reading view
        showRow('reading', 'reading thread theme claude terminal tokyo codex graphite black light') ? `<div class="setting-card">
          <div class="setting-label">Reading theme</div><div class="setting-detail">Stage, code cards, and accent tones for Thread view.</div>
          <div class="theme-swatch-grid">
            ${THREAD_THEMES.map(t => `<button class="theme-swatch-btn${cfg.visualTheme === t.id ? ' is-active' : ''}" type="button" data-cfg-vis="${t.id}">
              <div class="theme-swatch-bar"><span style="flex:1;background:${t.code}"></span><span style="flex:2;background:${t.background}"></span><span style="width:14px;background:${t.accent}"></span></div>
              <span style="font-size:12px;font-weight:500">${escHtml(t.label)}</span>
            </button>`).join('')}
          </div>
        </div>` : '',
        showRow('reading', 'reading font size width') ? `<div class="setting-card">
          <div class="setting-row" style="margin-bottom:10px">
            <div><div class="setting-label">Reading font</div></div>
            <select class="select-input" style="width:180px" data-cfg-select="readingFont">
              ${['Avenir Next', 'system', 'serif', 'rounded', 'mono'].map(f => `<option value="${f}" ${cfg.readingFont === f ? 'selected' : ''}>${f}</option>`).join('')}
            </select>
          </div>
          <div class="setting-row" style="margin-bottom:10px">
            <div><div class="setting-label">Reading text size (${cfg.readingSize}px)</div></div>
            <input type="range" min="11" max="24" value="${cfg.readingSize}" data-cfg-num="readingSize">
          </div>
          <div class="setting-row">
            <div><div class="setting-label">Reading column width (${cfg.readingWidth}%)</div></div>
            <input type="range" min="45" max="100" value="${cfg.readingWidth}" data-cfg-num="readingWidth">
          </div>
        </div>` : '',
        toggleRow('reading', 'visual all thread', 'visualAll', 'Show every agent as a thread', 'Open new agents in Thread view by default.'),

        // Terminal
        showRow('terminal', 'terminal font family size') ? `<div class="setting-card">
          <div class="setting-row" style="margin-bottom:10px">
            <div><div class="setting-label">Terminal font</div></div>
            <select class="select-input" style="width:180px" data-cfg-select="terminalFontFamily">
              ${['SF Mono', 'Menlo', 'JetBrains Mono', 'Monaco', 'Courier New'].map(f => `<option value="${f}" ${cfg.terminalFontFamily === f ? 'selected' : ''}>${f}</option>`).join('')}
            </select>
          </div>
          <div class="setting-row">
            <div><div class="setting-label">Terminal font size (${cfg.terminalFontSize}px)</div></div>
            <input type="range" min="10" max="26" value="${cfg.terminalFontSize}" data-cfg-num="terminalFontSize">
          </div>
        </div>` : '',

        // New agents
        showRow('agents', 'default harness mode folder') ? `<div class="setting-card">
          <div class="setting-row" style="margin-bottom:10px">
            <div><div class="setting-label">Default harness</div></div>
            <select class="select-input" style="width:180px" data-cfg-select="defaultHarness">
              ${CANONICAL_HARNESSES.map(h => `<option value="${h.id}" ${cfg.defaultHarness === h.id ? 'selected' : ''}>${h.label}</option>`).join('')}
            </select>
          </div>
          <div class="setting-row" style="margin-bottom:10px">
            <div><div class="setting-label">Default mode</div></div>
            <select class="select-input" style="width:180px" data-cfg-select="defaultMode">
              ${['edits', 'auto', 'plan', 'full'].map(m => `<option value="${m}" ${cfg.defaultMode === m ? 'selected' : ''}>${m}</option>`).join('')}
            </select>
          </div>
          <div class="setting-row">
            <div><div class="setting-label">Default folder</div></div>
            <input id="cfg-def-folder" class="text-input" style="width:220px" value="${escHtml(cfg.defaultFolder || '')}" placeholder="~">
          </div>
        </div>` : '',

        // Keys
        showRow('keys', 'shortcuts keys') ? `<div class="setting-card">
          ${[
            ['New agent', 'Ctrl+T'], ['New category', 'Ctrl+N'], ['Resume conversation', 'Ctrl+O'],
            ['Search agents', 'Ctrl+K'], ['Commands palette', 'Ctrl+Shift+P'], ['Settings', 'Ctrl+,'],
            ['Toggle sidebar', 'Ctrl+B'], ['Find in terminal', 'Ctrl+F'], ['Switch model & thinking', 'Ctrl+J'], ['Jump to attention', 'Ctrl+Alt+J'],
            ['Switch session 1–9', 'Ctrl+1..9'], ['Toggle thread / terminal', 'Esc'],
          ].map(([a, k]) => `<div class="setting-row" style="padding:4px 0"><span style="font-size:12.5px">${a}</span><span class="pill-badge">${k}</span></div>`).join('')}
        </div>` : '',

        // Advanced
        showRow('advanced', 'config path overdue') ? `<div class="setting-card">
          <div class="setting-label">Config file</div>
          <div style="font-family:var(--code-font);font-size:11.5px;color:var(--text-secondary);margin-top:4px">${escHtml(cfg.configPath || '~/.lapis-next/config.json')}</div>
        </div>` : '',
      ].filter(Boolean).join('');

      host.innerHTML = `<div class="settings-shell">
        <div class="settings-nav">
          <div class="modal-search-box" style="margin-bottom:4px;padding:6px 9px">
            <input id="settings-search" type="text" placeholder="Search settings…" value="${escHtml(query)}">
          </div>
          ${sections.map(s => `<button class="settings-nav-item${!q && activeSec === s.id ? ' is-active' : ''}" type="button" data-sec="${s.id}">${s.title}</button>`).join('')}
        </div>
        <div class="settings-content">
          <div class="modal-header">
            <div class="modal-title">${q ? 'Search Results' : sections.find(s => s.id === activeSec).title}</div>
            <button class="modal-close-btn" type="button" data-close-modal="1">✕</button>
          </div>
          <div class="modal-body">${bodyRows || '<div style="padding:40px;text-align:center;color:var(--text-tertiary)">No matching settings</div>'}</div>
        </div>
      </div>`;

      host.querySelector('[data-close-modal]').onclick = closeModal;
      const sInp = document.getElementById('settings-search');
      sInp.oninput = (e) => { query = e.target.value; renderSettings(); const el = document.getElementById('settings-search'); el.focus(); el.setSelectionRange(query.length, query.length); };
      host.querySelectorAll('[data-sec]').forEach(b => b.onclick = () => { query = ''; activeSec = b.getAttribute('data-sec'); renderSettings(); });
      host.querySelectorAll('[data-cfg-bool]').forEach(cb => cb.onchange = () => saveConfig(c => { c[cb.getAttribute('data-cfg-bool')] = cb.checked; }));
      host.querySelectorAll('[data-cfg-app]').forEach(b => b.onclick = () => saveConfig(c => {
        const ch = b.getAttribute('data-cfg-app');
        c.appearance = ch;
        if (ch === 'light') { c.visualTheme = c.lightVisualTheme; if (c.windowTheme !== 'daylight') c.windowTheme = 'daylight'; }
        else if (ch === 'dark') { c.visualTheme = c.darkVisualTheme; if (c.windowTheme === 'daylight') c.windowTheme = 'lapis'; }
      }).then(renderSettings));
      host.querySelectorAll('[data-cfg-win]').forEach(b => b.onclick = () => saveConfig(c => { c.windowTheme = b.getAttribute('data-cfg-win'); }).then(renderSettings));
      host.querySelectorAll('[data-cfg-vis]').forEach(b => b.onclick = () => saveConfig(c => {
        const vid = b.getAttribute('data-cfg-vis');
        c.visualTheme = vid;
        const th = THREAD_THEMES.find(t => t.id === vid);
        if (th) {
          if (th.isLight) { c.lightVisualTheme = vid; c.appearance = 'light'; }
          else if (vid !== 'terminal') { c.darkVisualTheme = vid; c.appearance = 'dark'; }
        }
      }).then(renderSettings));
      host.querySelectorAll('[data-cfg-str]').forEach(b => b.onclick = () => {
        const [k, v] = b.getAttribute('data-cfg-str').split(':');
        saveConfig(c => { c[k] = v; }).then(renderSettings);
      });
      host.querySelectorAll('[data-cfg-select]').forEach(sel => sel.onchange = () => saveConfig(c => { c[sel.getAttribute('data-cfg-select')] = sel.value; }).then(renderSettings));
      host.querySelectorAll('[data-cfg-num]').forEach(rng => rng.onchange = () => saveConfig(c => { c[rng.getAttribute('data-cfg-num')] = Number(rng.value); }).then(renderSettings));
      host.querySelectorAll('[data-chime]').forEach(b => b.onclick = () => rpc({ op: 'playChime', kind: b.getAttribute('data-chime') }).catch(() => {}));
      const df = document.getElementById('cfg-def-folder');
      if (df) df.onchange = () => saveConfig(c => { c.defaultFolder = df.value; });
    };
    renderSettings();
  }

  // --- Usage Modal ---
  async function openUsageModal() {
    state.activeModal = 'usage';
    openModalShell({
      width: 640,
      height: 560,
      headerHtml: '<span>Usage</span>',
      bodyHtml: '<div style="padding:40px;text-align:center;color:var(--text-secondary)">Loading local token usage…</div>',
      footerHtml: '<span>Esc Close</span><button id="usage-refresh" class="ghost-pill-btn" type="button">Refresh</button>',
    });

    const load = async () => {
      try {
        const res = await apiGet('/api/usage');
        const u = res.summary || res;
        const daily = (u.daily || []).slice(-30);
        const maxTok = Math.max(1, ...daily.map(d => d.tokens || 0));
        const bars = daily.map((d, i) => {
          const pct = Math.max(d.tokens > 0 ? 4 : 1, Math.round((d.tokens / maxTok) * 68));
          const x = i * (100 / Math.max(1, daily.length));
          const w = (100 / Math.max(1, daily.length)) * 0.72;
          return `<rect x="${x.toFixed(2)}%" y="${70 - pct}" width="${w.toFixed(2)}%" height="${pct}" rx="1.5" fill="${d.tokens > 0 ? 'var(--accent)' : 'var(--hairline)'}" opacity="${d.tokens > 0 ? '0.88' : '0.6'}"><title>${escHtml(d.date)}: ${formatCompactTokens(d.tokens)}</title></rect>`;
        }).join('');

        const provs = (u.providers || []).map(p => `<div class="setting-card">
          <div class="setting-row">
            <div style="display:flex;align-items:center;gap:8px">
              <span style="color:var(--accent)">${harnessMarkSvg(p.provider.toLowerCase().includes('claude') ? 'claude' : p.provider.toLowerCase().includes('codex') ? 'codex' : 'agy', 15)}</span>
              <strong>${escHtml(p.provider)}</strong>
              <span style="font-size:11px;color:var(--text-tertiary)">${p.sessionsCount} sessions</span>
            </div>
            <div style="font-family:var(--code-font);font-size:11.5px;color:var(--text-secondary)">Today ${formatCompactTokens(p.todayTokens)} · <strong style="color:var(--text-primary)">30d ${formatCompactTokens(p.monthTokens)}</strong></div>
          </div>
          ${(p.topModels || []).slice(0, 4).map(m => `<div class="setting-row" style="margin-top:6px;font-size:11.5px;color:var(--text-secondary)"><span>${escHtml(displayModelName(m.model))}</span><span style="font-family:var(--code-font)">${formatCompactTokens(m.tokens)}</span></div>`).join('')}
        </div>`).join('');

        document.querySelector('#modal-host .modal-body').innerHTML = `
          <div class="usage-tiles">
            <div class="usage-tile"><div class="usage-tile-k">TODAY</div><div class="usage-tile-v">${formatCompactTokens(u.todayTokens)}</div></div>
            <div class="usage-tile"><div class="usage-tile-k">LAST 30 DAYS</div><div class="usage-tile-v">${formatCompactTokens(u.monthTokens)}</div></div>
          </div>
          <div class="setting-card">
            <div class="setting-row" style="margin-bottom:8px"><span class="usage-tile-k">30-DAY ACTIVITY</span><span class="usage-tile-k">Peak ${formatCompactTokens(maxTok)}/day</span></div>
            <svg width="100%" height="72" aria-label="30-day usage">${bars}</svg>
          </div>
          ${provs}
        `;
      } catch (e) {
        document.querySelector('#modal-host .modal-body').innerHTML = renderFaultBarHtml('Usage error', e.message);
      }
    };
    load();
    document.getElementById('usage-refresh').onclick = load;
  }

  // --- Tools Health Modal ---
  async function openToolsModal() {
    state.activeModal = 'tools';
    openModalShell({
      width: 640,
      height: 540,
      headerHtml: '<span>Known Agent Commands</span>',
      bodyHtml: '<div style="padding:40px;text-align:center;color:var(--text-secondary)">Probing installed agent CLIs…</div>',
      footerHtml: '<span>Esc Close</span><button id="tools-reprobe" class="ghost-pill-btn" type="button">Check all</button>',
    });

    const load = async (force = false) => {
      try {
        const res = await apiGet(`/api/tools${force ? '?force=1' : ''}`);
        const tools = res.tools || [];
        document.querySelector('#modal-host .modal-body').innerHTML = tools.map(t => {
          const ok = ['ok', 'working', 'present'].includes(String(t.state || '').toLowerCase());
          const col = ok ? 'var(--added)' : t.state === 'missing' ? 'var(--text-tertiary)' : 'var(--fault)';
          return `<div class="setting-card">
            <div class="setting-row">
              <div style="display:flex;align-items:center;gap:10px">
                ${harnessMarkSvg(t.id, 17)}
                <strong>${escHtml(t.label || t.id)}</strong>
              </div>
              <span class="pill-badge" style="color:${col};border-color:${col}">${escHtml(t.state)}</span>
            </div>
            ${t.detail ? `<div class="setting-detail" style="margin-top:6px">${escHtml(t.detail)}</div>` : ''}
            ${t.command ? `<div style="font-family:var(--code-font);font-size:11px;color:var(--text-tertiary);margin-top:4px">${escHtml(shortenPath(t.command))}</div>` : ''}
          </div>`;
        }).join('');
      } catch (e) {
        document.querySelector('#modal-host .modal-body').innerHTML = renderFaultBarHtml('Probe failed', e.message);
      }
    };
    load(false);
    document.getElementById('tools-reprobe').onclick = () => load(true);
  }

  // --- Attention Queue Modal ---
  function openAttentionModal() {
    state.activeModal = 'attention';
    const flagged = state.sessions.filter(s => (s.attentionRequests && s.attentionRequests.length) || s.needsMe);
    openModalShell({
      width: 640,
      height: 500,
      headerHtml: '<span>Attention Requests</span>',
      bodyHtml: flagged.length
        ? flagged.map(s => `<div class="setting-card">
            <div class="setting-row">
              <div style="display:flex;align-items:center;gap:9px">
                <span style="color:var(--attention)">${harnessMarkSvg(s.harness, 16)}</span>
                <div><div class="setting-label">${escHtml(displayTitleForSession(s))}</div><div class="setting-detail">${escHtml(s.category)}</div></div>
              </div>
              <button class="primary-pill-btn" type="button" data-jump-attn="${escHtml(s.id)}">Jump to Session</button>
            </div>
            ${s.judgeReason ? `<div class="setting-detail" style="margin-top:8px">${escHtml(s.judgeReason)}</div>` : ''}
            ${(s.attentionRequests || []).map(a => `<div style="margin-top:6px;padding:6px 8px;background:var(--code-bg);border-radius:5px;font-family:var(--code-font);font-size:11.5px">${escHtml(a.summary || a.command)}</div>`).join('')}
          </div>`).join('')
        : '<div style="padding:48px;text-align:center;color:var(--text-secondary)">All clear — no agents waiting for input.</div>',
      footerHtml: `<span>${flagged.length} sessions needing attention</span><button class="ghost-pill-btn" type="button" data-close-modal="1">Close</button>`,
    });
    document.getElementById('modal-host').querySelectorAll('[data-jump-attn]').forEach(b => {
      b.onclick = () => { const id = b.getAttribute('data-jump-attn'); closeModal(); selectSession(id); };
    });
  }

  // --- Simple Input Modal (New Category / Rename) ---
  function openTextPromptModal({ title, label, initial = '', placeholder = '', onSubmit }) {
    state.activeModal = 'prompt';
    openModalShell({
      width: 400,
      headerHtml: `<span>${escHtml(title)}</span>`,
      bodyHtml: `<span class="field-label" style="margin-top:0">${escHtml(label)}</span>
        <input id="prompt-modal-inp" class="text-input" type="text" value="${escHtml(initial)}" placeholder="${escHtml(placeholder)}">`,
      footerHtml: `<button class="ghost-pill-btn" type="button" data-close-modal="1">Cancel</button>
        <button id="prompt-modal-ok" class="primary-pill-btn" type="button">Save</button>`,
    });
    const inp = document.getElementById('prompt-modal-inp');
    inp.focus();
    inp.select();
    const go = () => {
      const val = inp.value.trim();
      closeModal();
      if (val) onSubmit(val);
    };
    document.getElementById('prompt-modal-ok').onclick = go;
    inp.onkeydown = (e) => { if (e.key === 'Enter') go(); };
  }

  // --- Ctrl+Shift+P: Commands Palette ---
  function openCommandPalette() {
    state.activeModal = 'palette';
    const actions = [
      { id: 'newAgent', title: 'New Agent', shortcut: 'Ctrl+T', run: () => openNewAgentWizard() },
      { id: 'newTerminal', title: 'New Terminal', shortcut: 'Ctrl+Shift+N', run: () => quickSpawnTerminal() },
      { id: 'newCategory', title: 'New Category', shortcut: 'Ctrl+N', run: () => openNewCategoryModal([]) },
      { id: 'resume', title: 'Resume Conversation', shortcut: 'Ctrl+O', run: () => openResumeModal() },
      { id: 'search', title: 'Search Agents & Transcripts', shortcut: 'Ctrl+K', run: () => openSearchModal() },
      { id: 'toggleView', title: 'Toggle Thread / Terminal', shortcut: 'Esc', run: () => toggleViewMode() },
      { id: 'toggleSidebar', title: 'Toggle Sidebar', shortcut: 'Ctrl+B', run: () => saveConfig(c => { c.sidebarVisible = !c.sidebarVisible; }) },
      { id: 'togglePreviews', title: 'Toggle Bottom Previews', shortcut: '', run: () => saveConfig(c => { c.previewsVisible = !c.previewsVisible; }) },
      { id: 'findTerm', title: 'Find in Terminal', shortcut: 'Ctrl+F', run: () => openTerminalFind() },
      { id: 'reopenClosed', title: 'Reopen Closed Session', shortcut: 'Ctrl+Shift+T', run: () => reopenClosedSession() },
      { id: 'settings', title: 'Settings', shortcut: 'Ctrl+,', run: () => openSettingsModal() },
      { id: 'tools', title: 'Tools Health Probe', shortcut: '', run: () => openToolsModal() },
      { id: 'usage', title: 'Usage Summary', shortcut: '', run: () => openUsageModal() },
      { id: 'attention', title: 'Attention Queue', shortcut: '', run: () => openAttentionModal() },
      { id: 'switchModel', title: 'Switch Model & Thinking', shortcut: 'Ctrl+J', run: () => openModelFlyout(document.getElementById('model-picker-btn')) },
      { id: 'nextAttention', title: 'Jump to Next Attention', shortcut: 'Ctrl+Alt+J', run: () => jumpNextAttention() },
      { id: 'clearPings', title: 'Clear All Notifications', shortcut: '', run: () => clearAllPings() },
      { id: 'syncMirror', title: 'Sync Live Lapis Workspace', shortcut: '', run: () => rpc({ op: 'syncMirror' }).then(() => refreshSessions()) },
      { id: 'textBigger', title: 'Text Size Bigger', shortcut: 'Ctrl+=', run: () => saveConfig(c => { c.readingSize = Math.min(24, (c.readingSize || 16) + 1); }) },
      { id: 'textSmaller', title: 'Text Size Smaller', shortcut: 'Ctrl+-', run: () => saveConfig(c => { c.readingSize = Math.max(11, (c.readingSize || 16) - 1); }) },
      { id: 'textReset', title: 'Reset Text Size', shortcut: 'Ctrl+0', run: () => saveConfig(c => { c.readingSize = 16; }) },
    ];

    let selIdx = 0;
    let filtered = [];

    openModalShell({
      width: 580,
      height: 460,
      headerHtml: '<span>Commands</span>',
      bodyHtml: `<div class="modal-search-box"><input id="pal-inp" type="text" placeholder="Type a command or agent name…"></div>
        <div id="pal-list"></div>`,
      footerHtml: '<span>↑↓ Select · ↵ Run · Esc Close</span><span id="pal-count"></span>',
    });

    const inp = document.getElementById('pal-inp');
    const listEl = document.getElementById('pal-list');
    const cntEl = document.getElementById('pal-count');
    inp.focus();

    const renderPal = () => {
      const q = inp.value.trim().toLowerCase();
      const aItems = actions.filter(a => !q || a.title.toLowerCase().includes(q)).map(a => ({ kind: 'action', a }));
      const sItems = state.sessions.filter(s => !q || `${s.title} ${s.category} ${s.harness} ${s.cwd}`.toLowerCase().includes(q)).map(s => ({ kind: 'session', s }));
      filtered = [...aItems, ...sItems];
      if (selIdx >= filtered.length) selIdx = 0;
      cntEl.textContent = `${filtered.length} items`;

      listEl.innerHTML = filtered.map((e, i) => {
        if (e.kind === 'action') {
          return `<button class="modal-list-row${i === selIdx ? ' is-active' : ''}" type="button" data-pal-idx="${i}">
            <span style="flex:1;font-size:13px">${escHtml(e.a.title)}</span>
            ${e.a.shortcut ? `<span class="pill-badge">${escHtml(e.a.shortcut)}</span>` : ''}
          </button>`;
        }
        return `<button class="modal-list-row${i === selIdx ? ' is-active' : ''}" type="button" data-pal-idx="${i}">
          <span>${harnessMarkSvg(e.s.harness, 14)}</span>
          <span style="flex:1;font-size:13px">${escHtml(displayTitleForSession(e.s))}</span>
          <span class="pill-badge">${escHtml(e.s.category)}</span>
        </button>`;
      }).join('');
    };

    const runEntry = (entry) => {
      closeModal();
      if (!entry) return;
      if (entry.kind === 'action') entry.a.run();
      else selectSession(entry.s.id);
    };

    renderPal();
    inp.oninput = () => { selIdx = 0; renderPal(); };
    inp.onkeydown = (e) => {
      if (e.key === 'ArrowDown') { e.preventDefault(); if (filtered.length) { selIdx = (selIdx + 1) % filtered.length; renderPal(); } }
      else if (e.key === 'ArrowUp') { e.preventDefault(); if (filtered.length) { selIdx = (selIdx - 1 + filtered.length) % filtered.length; renderPal(); } }
      else if (e.key === 'Enter') runEntry(filtered[selIdx]);
    };
    listEl.onclick = (e) => {
      const btn = e.target.closest('[data-pal-idx]');
      if (btn) runEntry(filtered[Number(btn.getAttribute('data-pal-idx'))]);
    };
  }

  // =========================================================================
  // 13. Workspace Actions & Context Menus
  // =========================================================================

  function openNewCategoryModal(moveIds = []) {
    openTextPromptModal({
      title: 'New Category',
      label: 'Category name',
      placeholder: 'e.g. kernels, apps, research',
      onSubmit: async (name) => {
        try {
          await rpc({ op: 'createCategory', name, color: null });
          for (const id of moveIds) {
            await rpc({ op: 'moveSession', id, category: name, index: null });
          }
          await refreshSessions();
        } catch (e) { toast(e.message, true); }
      },
    });
  }

  async function quickSpawnTerminal() {
    const s = currentSession();
    try {
      const res = await rpc({
        op: 'spawn',
        title: 'shell',
        category: s ? s.category : 'general',
        harness: 'shell',
        program: null,
        args: null,
        cwd: s ? s.cwd : null,
        cols: null,
        rows: null,
        model: null,
        effort: null,
        conversation_path: null,
        remote_host: null,
        mode: null,
      });
      await refreshSessions();
      if (res.session && res.session.id) selectSession(res.session.id);
    } catch (e) { toast(e.message, true); }
  }

  async function reopenClosedSession() {
    try {
      const res = await rpc({ op: 'reopenClosed' });
      await refreshSessions();
      if (res.session && res.session.id) selectSession(res.session.id);
    } catch (e) { toast(e.message, true); }
  }

  async function clearAllPings() {
    for (const s of state.sessions) {
      s.unseen = false;
      if (!s.attentionRequests || !s.attentionRequests.length) {
        s.needsMe = false;
      }
    }
    renderSidebar();
    await rpc({ op: 'markAllSeen' }).catch(() => {});
    refreshSessions();
  }

  function jumpNextAttention() {
    const idx = state.sessions.findIndex(s => s.id === state.selectedSessionId);
    const ordered = idx >= 0
      ? [...state.sessions.slice(idx + 1), ...state.sessions.slice(0, idx)]
      : state.sessions.filter(s => s.id !== state.selectedSessionId);
    const eligible = ordered.filter(
      s => (s.attentionRequests && s.attentionRequests.length)
        || (s.status !== 'working' && (s.needsMe || s.unseen || Boolean(s.offer)))
    );
    const hit = eligible.find(s => s.attentionRequests && s.attentionRequests.length)
      || eligible.find(s => s.needsMe)
      || eligible.find(s => s.unseen)
      || eligible[0];
    if (hit) selectSession(hit.id);
    else toast('No agents need attention right now');
  }

  function openTerminalFind() {
    const s = currentSession();
    if (!s || s.viewMode === 'thread') return;
    state.termFindOpen = true;
    document.getElementById('term-find-bar').hidden = false;
    const inp = document.getElementById('term-find-input');
    inp.focus();
    inp.select();
  }

  function closeContextMenu() {
    document.getElementById('context-menu').hidden = true;
  }

  function showContextMenu(x, y, html, onAction) {
    const menu = document.getElementById('context-menu');
    menu.innerHTML = html;
    menu.hidden = false;
    const mw = 216;
    const mh = menu.offsetHeight || 220;
    menu.style.left = `${Math.min(x, window.innerWidth - mw - 8)}px`;
    menu.style.top = `${Math.min(y, window.innerHeight - mh - 8)}px`;
    menu.onclick = (e) => {
      const btn = e.target.closest('[data-ctx]');
      if (!btn) return;
      closeContextMenu();
      onAction(btn.getAttribute('data-ctx'), btn);
    };
  }

  // =========================================================================
  // 14. Event Wiring & Bootstrap
  // =========================================================================

  function wireEvents() {
    // Sidebar clicks, multi-select, category/session drag-drop, context menu
    const sbCats = document.getElementById('sidebar-categories');
    const sbNewBtn = document.getElementById('sidebar-new-btn');
    let dragState = null; // { kind: 'category', name } | { kind: 'session', ids: string[] }

    function clearDragIndicators() {
      sbCats.querySelectorAll('.drag-over, .drag-before, .drag-after, .drop-before, .drop-after')
        .forEach(el => el.classList.remove('drag-over', 'drag-before', 'drag-after', 'drop-before', 'drop-after'));
      sbNewBtn.classList.remove('drag-over');
    }

    sbCats.addEventListener('click', (e) => {
      const row = e.target.closest('.session-row');
      if (!row) return;
      const sid = row.getAttribute('data-session-id');
      if (!sid) return;
      if (e.ctrlKey || e.metaKey) {
        if (state.selectedAgentIds.size === 0 && state.selectedSessionId) {
          state.selectedAgentIds.add(state.selectedSessionId);
        }
        if (state.selectedAgentIds.has(sid)) state.selectedAgentIds.delete(sid);
        else state.selectedAgentIds.add(sid);
        state.lastClickedAgentId = sid;
        if (!state.selectedSessionId) selectSession(sid);
        else renderSidebar();
        return;
      }
      if (e.shiftKey) {
        const visibleIds = [...sbCats.querySelectorAll('.session-row')].map(el => el.getAttribute('data-session-id'));
        const anchor = state.lastClickedAgentId || state.selectedSessionId || sid;
        const aIdx = visibleIds.indexOf(anchor);
        const bIdx = visibleIds.indexOf(sid);
        if (aIdx >= 0 && bIdx >= 0) {
          const [lo, hi] = aIdx <= bIdx ? [aIdx, bIdx] : [bIdx, aIdx];
          state.selectedAgentIds = new Set(visibleIds.slice(lo, hi + 1));
          renderSidebar();
          return;
        }
      }
      state.selectedAgentIds = new Set([sid]);
      state.lastClickedAgentId = sid;
      selectSession(sid);
    });

    sbCats.addEventListener('dragstart', (e) => {
      const catHdr = e.target.closest('.cat-header');
      if (catHdr) {
        const name = catHdr.getAttribute('data-cat-header');
        dragState = { kind: 'category', name };
        e.dataTransfer.effectAllowed = 'move';
        e.dataTransfer.setData('text/plain', `__lapis_category__:${name}`);
        return;
      }
      const row = e.target.closest('.session-row');
      if (row) {
        const sid = row.getAttribute('data-session-id');
        let ids;
        if (state.selectedAgentIds.has(sid) && state.selectedAgentIds.size > 1) {
          ids = state.sessions.map(s => s.id).filter(id => state.selectedAgentIds.has(id));
        } else {
          ids = [sid];
        }
        dragState = { kind: 'session', ids };
        e.dataTransfer.effectAllowed = 'move';
        e.dataTransfer.setData('text/plain', sid);
      }
    });

    sbCats.addEventListener('dragend', () => {
      dragState = null;
      clearDragIndicators();
    });

    sbCats.addEventListener('dragover', (e) => {
      if (!dragState) return;
      e.preventDefault();
      e.dataTransfer.dropEffect = 'move';
      clearDragIndicators();

      if (dragState.kind === 'category') {
        const sec = e.target.closest('.cat-section');
        if (sec && sec.getAttribute('data-category') !== dragState.name) {
          const rect = sec.getBoundingClientRect();
          sec.classList.add(e.clientY < rect.top + rect.height / 2 ? 'drag-before' : 'drag-after');
        }
        return;
      }

      const row = e.target.closest('.session-row');
      if (row && !dragState.ids.includes(row.getAttribute('data-session-id'))) {
        const rect = row.getBoundingClientRect();
        row.classList.add(e.clientY < rect.top + rect.height / 2 ? 'drop-before' : 'drop-after');
        return;
      }

      const sec = e.target.closest('.cat-section');
      if (sec) sec.classList.add('drag-over');
    });

    sbCats.addEventListener('dragleave', (e) => {
      if (!sbCats.contains(e.relatedTarget)) clearDragIndicators();
    });

    sbCats.addEventListener('drop', async (e) => {
      if (!dragState) return;
      e.preventDefault();
      const activeDrag = dragState;
      dragState = null;

      if (activeDrag.kind === 'category') {
        const sec = e.target.closest('.cat-section');
        clearDragIndicators();
        if (!sec) return;
        const targetCat = sec.getAttribute('data-category');
        if (!targetCat || targetCat === activeDrag.name) return;
        const catNames = state.categories.map(c => c.name);
        const fromIdx = catNames.indexOf(activeDrag.name);
        const toSecIdx = catNames.indexOf(targetCat);
        if (fromIdx < 0 || toSecIdx < 0) return;
        const rect = sec.getBoundingClientRect();
        const after = e.clientY >= rect.top + rect.height / 2;
        let insertIdx = toSecIdx + (after ? 1 : 0);
        if (fromIdx < insertIdx) insertIdx -= 1;
        await rpc({ op: 'reorderCategory', name: activeDrag.name, index: Math.max(0, insertIdx) })
          .catch(err => toast(err.message, true));
        refreshSessions();
        return;
      }

      const targetRow = e.target.closest('.session-row');
      const targetSec = e.target.closest('.cat-section');
      clearDragIndicators();
      if (!targetSec) return;
      const targetCat = targetSec.getAttribute('data-category');
      if (!targetCat) return;

      if (targetRow) {
        const targetSid = targetRow.getAttribute('data-session-id');
        if (activeDrag.ids.includes(targetSid)) return;
        const rect = targetRow.getBoundingClientRect();
        const after = e.clientY >= rect.top + rect.height / 2;
        const remainingInCat = state.sessions
          .filter(s => s.category === targetCat && !activeDrag.ids.includes(s.id));
        let catIndex = remainingInCat.findIndex(s => s.id === targetSid);
        if (catIndex < 0) catIndex = remainingInCat.length;
        else if (after) catIndex += 1;

        for (let i = 0; i < activeDrag.ids.length; i++) {
          await rpc({ op: 'moveSession', id: activeDrag.ids[i], category: targetCat, index: catIndex + i })
            .catch(err => toast(err.message, true));
        }
      } else {
        for (const id of activeDrag.ids) {
          await rpc({ op: 'moveSession', id, category: targetCat, index: null })
            .catch(err => toast(err.message, true));
        }
      }
      refreshSessions();
    });

    sbNewBtn.addEventListener('dragover', (e) => {
      if (dragState && dragState.kind === 'session') {
        e.preventDefault();
        sbNewBtn.classList.add('drag-over');
      }
    });
    sbNewBtn.addEventListener('dragleave', () => sbNewBtn.classList.remove('drag-over'));
    sbNewBtn.addEventListener('drop', (e) => {
      sbNewBtn.classList.remove('drag-over');
      if (dragState && dragState.kind === 'session') {
        e.preventDefault();
        const ids = dragState.ids.slice();
        dragState = null;
        openNewCategoryModal(ids);
      }
    });

    sbCats.addEventListener('contextmenu', (e) => {
      const row = e.target.closest('.session-row');
      if (row) {
        e.preventDefault();
        const s = state.sessions.find(x => x.id === row.getAttribute('data-session-id'));
        if (!s) return;
        const moveOpts = state.categories.map(c => `<button class="ctx-item" type="button" data-ctx="move:${escHtml(c.name)}">
          <span>Move → ${escHtml(c.name)}</span>${c.name === s.category ? '<span>✓</span>' : ''}
        </button>`).join('');
        showContextMenu(e.clientX, e.clientY, `
          <button class="ctx-item" type="button" data-ctx="rename">Rename…</button>
          <button class="ctx-item" type="button" data-ctx="toggle">${s.viewMode === 'thread' ? 'Switch to Terminal' : 'Switch to Thread'}</button>
          <button class="ctx-item" type="button" data-ctx="restart">Restart Session</button>
          <div class="ctx-sep"></div>
          ${moveOpts}
          <div class="ctx-sep"></div>
          <button class="ctx-item" type="button" data-ctx="copyCwd">Copy Folder Path</button>
          <button class="ctx-item" type="button" data-ctx="copyId">Copy Session ID</button>
          <div class="ctx-sep"></div>
          <button class="ctx-item is-danger" type="button" data-ctx="close">Close Session</button>
        `, async (act) => {
          if (act === 'rename') {
            openTextPromptModal({
              title: 'Rename Session', label: 'Title', initial: s.title,
              onSubmit: (title) => rpc({ op: 'renameSession', id: s.id, title }).then(refreshSessions),
            });
          } else if (act === 'toggle') {
            toggleViewMode(s);
          } else if (act === 'restart') {
            await rpc({ op: 'restartSession', id: s.id }).catch(err => toast(err.message, true));
            refreshSessions();
          } else if (act.startsWith('move:')) {
            const targetCat = act.slice(5);
            const moveIds = (state.selectedAgentIds.has(s.id) && state.selectedAgentIds.size > 1)
              ? [...state.selectedAgentIds]
              : [s.id];
            for (const mid of moveIds) {
              await rpc({ op: 'moveSession', id: mid, category: targetCat, index: null }).catch(err => toast(err.message, true));
            }
            refreshSessions();
          } else if (act === 'copyCwd') {
            copyText(s.cwd || ''); toast('Folder path copied');
          } else if (act === 'copyId') {
            copyText(s.id); toast('Session ID copied');
          } else if (act === 'close') {
            await rpc({ op: 'kill', id: s.id }).catch(err => toast(err.message, true));
            refreshSessions();
          }
        });
        return;
      }

      const hdr = e.target.closest('.cat-header');
      if (hdr) {
        e.preventDefault();
        const cat = hdr.getAttribute('data-cat-header');
        const sessionsInCat = state.sessions.filter(s => s.category === cat);
        const swatches = CATEGORY_SWATCHES.map(sw => `<button class="swatch-dot" type="button" data-ctx="color:${sw.darkHex}" title="${sw.label}" style="background:${state.isLight ? sw.lightHex : sw.darkHex}"></button>`).join('');
        showContextMenu(e.clientX, e.clientY, `
          <button class="ctx-item" type="button" data-ctx="newAgent">New Agent in Category…</button>
          <button class="ctx-item" type="button" data-ctx="renameCat">Rename Category…</button>
          <div class="ctx-sub-swatches">${swatches}</div>
          ${sessionsInCat.length === 0 && state.categories.length > 1 ? '<button class="ctx-item is-danger" type="button" data-ctx="removeCat">Remove Category</button>' : ''}
          <div class="ctx-sep"></div>
          <button class="ctx-item" type="button" data-ctx="settings">Settings…</button>
        `, async (act) => {
          if (act === 'newAgent') openNewAgentWizard(cat);
          else if (act === 'renameCat') {
            openTextPromptModal({
              title: 'Rename Category', label: 'Name', initial: cat,
              onSubmit: (newName) => rpc({ op: 'renameCategory', old_name: cat, new_name: newName }).then(refreshSessions),
            });
          } else if (act.startsWith('color:')) {
            await rpc({ op: 'setCategoryColor', name: cat, color: act.slice(6) }).catch(err => toast(err.message, true));
            refreshSessions();
          } else if (act === 'removeCat') {
            await rpc({ op: 'removeCategory', name: cat }).catch(err => toast(err.message, true));
            refreshSessions();
          } else if (act === 'settings') {
            openSettingsModal();
          }
        });
      }
    });

    document.getElementById('sidebar-new-btn').onclick = () => openNewCategoryModal([]);
    document.getElementById('sidebar-new-btn').addEventListener('contextmenu', (e) => {
      e.preventDefault();
      showContextMenu(e.clientX, e.clientY, `
        <button class="ctx-item" type="button" data-ctx="newAgent">New Agent…</button>
        <button class="ctx-item" type="button" data-ctx="newCat">New Category…</button>
        <div class="ctx-sep"></div>
        <button class="ctx-item" type="button" data-ctx="palette">Commands…</button>
        <button class="ctx-item" type="button" data-ctx="settings">Settings…</button>
      `, (act) => {
        if (act === 'newAgent') openNewAgentWizard();
        else if (act === 'newCat') openNewCategoryModal([]);
        else if (act === 'palette') openCommandPalette();
        else if (act === 'settings') openSettingsModal();
      });
    });

    // Sidebar Resizer
    const resizer = document.getElementById('sidebar-resizer');
    resizer.addEventListener('mousedown', (e) => {
      e.preventDefault();
      resizer.classList.add('dragging');
      const onMove = (ev) => {
        const w = Math.max(180, Math.min(440, ev.clientX));
        state.config.sidebarWidth = w;
        document.documentElement.style.setProperty('--sidebar-width', `${w}px`);
      };
      const onUp = () => {
        resizer.classList.remove('dragging');
        window.removeEventListener('mousemove', onMove);
        window.removeEventListener('mouseup', onUp);
        saveConfig(c => { c.sidebarWidth = state.config.sidebarWidth; });
      };
      window.addEventListener('mousemove', onMove);
      window.addEventListener('mouseup', onUp);
    });

    // Thread Scroll & Interactions
    const threadScroll = document.getElementById('thread-scroll');
    threadScroll.addEventListener('scroll', updateScrollLatestButton);
    document.getElementById('scroll-latest-btn').onclick = () => {
      state.isNearBottom = true;
      threadScroll.scrollTo({ top: threadScroll.scrollHeight, behavior: 'smooth' });
      updateScrollLatestButton();
    };

    document.getElementById('thread-column').addEventListener('click', (e) => {
      const workBtn = e.target.closest('[data-toggle-work]');
      if (workBtn) {
        const id = workBtn.getAttribute('data-toggle-work');
        if (state.expandedWorkBlocks.has(id)) state.expandedWorkBlocks.delete(id);
        else state.expandedWorkBlocks.add(id);
        renderThreadView(true);
        return;
      }
      const stepBtn = e.target.closest('[data-toggle-step]');
      if (stepBtn && !stepBtn.disabled) {
        const id = stepBtn.getAttribute('data-toggle-step');
        if (state.expandedSteps.has(id)) state.expandedSteps.delete(id);
        else state.expandedSteps.add(id);
        renderThreadView(true);
        return;
      }
      const peerBtn = e.target.closest('[data-toggle-peer]');
      if (peerBtn) {
        const id = peerBtn.getAttribute('data-toggle-peer');
        if (state.expandedPeerTurns.has(id)) state.expandedPeerTurns.delete(id);
        else state.expandedPeerTurns.add(id);
        renderThreadView(true);
        return;
      }
      if (e.target.closest('[data-toggle-live-work]')) {
        state.expandedLiveWork = !state.expandedLiveWork;
        renderThreadView(true);
        return;
      }
      const taskBtn = e.target.closest('[data-toggle-task]');
      if (taskBtn) {
        const id = taskBtn.getAttribute('data-toggle-task');
        if (state.expandedTaskIds.has(id)) state.expandedTaskIds.delete(id);
        else state.expandedTaskIds.add(id);
        renderThreadView(true);
        return;
      }
      const copyP = e.target.closest('[data-copy-prompt]');
      if (copyP) {
        copyText(copyP.getAttribute('data-copy-prompt'));
        copyP.textContent = 'Copied';
        copyP.classList.add('copied');
        setTimeout(() => { copyP.textContent = 'Copy'; copyP.classList.remove('copied'); }, 1200);
        return;
      }
      const copyC = e.target.closest('[data-copy-code]');
      if (copyC) {
        copyText(copyC.getAttribute('data-copy-code'));
        copyC.textContent = 'Copied';
        copyC.classList.add('copied');
        copyC.parentElement.classList.add('copied');
        setTimeout(() => {
          copyC.textContent = 'Copy';
          copyC.classList.remove('copied');
          copyC.parentElement.classList.remove('copied');
        }, 1200);
        return;
      }
      const qSend = e.target.closest('[data-send-queued]');
      if (qSend) {
        const s = currentSession();
        if (!s) return;
        const idx = Number(qSend.getAttribute('data-send-queued'));
        const q = state.queuedPrompts.get(s.id) || [];
        const txt = q.splice(idx, 1)[0];
        if (txt) {
          rpc({ op: 'sendNow', id: s.id, text: txt }).then(() => refreshTranscript(s.id));
        }
        renderThreadView(true);
        return;
      }
      const disErr = e.target.closest('[data-dismiss-error]');
      if (disErr) {
        state.dismissedErrors.add(disErr.getAttribute('data-dismiss-error'));
        renderThreadView(true);
        return;
      }
      const fileLink = e.target.closest('[data-open-file]');
      if (fileLink) {
        e.preventDefault();
        openFileViewerModal(
          fileLink.getAttribute('data-open-file'),
          fileLink.getAttribute('data-file-line') || ''
        );
        return;
      }
      const lb = e.target.closest('[data-lightbox]');
      if (lb) {
        openLightbox(lb.getAttribute('data-lightbox'));
      }
    });

    // Composer wiring
    const ta = document.getElementById('composer-textarea');
    const card = document.getElementById('composer-card');
    ta.addEventListener('focus', () => card.classList.add('is-focused'));
    ta.addEventListener('blur', () => card.classList.remove('is-focused'));
    ta.addEventListener('input', () => {
      state.completionDismissed = false;
      autoGrowTextarea();
      updateCompletions();
      renderComposer();
    });

    ta.addEventListener('keydown', (e) => {
      const popVisible = !document.getElementById('completion-popover').hidden && state.completionItems.length > 0;
      if (popVisible) {
        if (e.key === 'ArrowDown') { e.preventDefault(); state.completionIndex = (state.completionIndex + 1) % state.completionItems.length; updateCompletions(); return; }
        if (e.key === 'ArrowUp') { e.preventDefault(); state.completionIndex = (state.completionIndex - 1 + state.completionItems.length) % state.completionItems.length; updateCompletions(); return; }
        if (e.key === 'Tab' || (e.key === 'Enter' && !e.shiftKey)) { e.preventDefault(); applyCompletion(state.completionIndex); return; }
        if (e.key === 'Escape') { e.preventDefault(); state.completionDismissed = true; document.getElementById('completion-popover').hidden = true; return; }
      }

      if (e.key === 'Enter' && !e.shiftKey) {
        e.preventDefault();
        submitPrompt(e.ctrlKey || e.metaKey);
        return;
      }

      if (e.key === 'Tab') {
        e.preventDefault();
        const s = currentSession();
        if (s && s.offer) {
          if (ta.value === s.offer.text) acceptOrSendOffer(true);
          else if (!ta.value) acceptOrSendOffer(false);
          else jumpNextAttention();
        } else if (!ta.value) {
          jumpNextAttention();
        }
        return;
      }

      if (e.key === 'Escape') {
        e.preventDefault();
        const s = currentSession();
        if (s && isSessionWorking(s)) {
          rpc({ op: 'send', id: s.id, text: '\x03' }).catch(() => {});
        } else {
          toggleViewMode();
        }
        return;
      }

      const s = currentSession();
      if (s && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) {
        const hist = state.promptHistory.get(s.id) || [];
        if (!hist.length) return;
        if (e.key === 'ArrowUp' && ta.selectionStart === 0 && ta.selectionEnd === 0) {
          e.preventDefault();
          if (state.historyCursor === null) { state.stashedDraft = ta.value; state.historyCursor = 0; }
          else if (state.historyCursor + 1 < hist.length) state.historyCursor++;
          ta.value = hist[state.historyCursor];
          autoGrowTextarea();
          renderComposer();
        } else if (e.key === 'ArrowDown' && ta.selectionStart === ta.value.length && state.historyCursor !== null) {
          e.preventDefault();
          if (state.historyCursor > 0) {
            state.historyCursor--;
            ta.value = hist[state.historyCursor];
          } else {
            state.historyCursor = null;
            ta.value = state.stashedDraft;
          }
          autoGrowTextarea();
          renderComposer();
        }
      }
    });

    document.getElementById('completion-popover').addEventListener('click', (e) => {
      const btn = e.target.closest('[data-complete-idx]');
      if (btn) applyCompletion(Number(btn.getAttribute('data-complete-idx')));
    });

    card.addEventListener('dragover', (e) => { e.preventDefault(); card.classList.add('is-drag-over'); });
    card.addEventListener('dragleave', () => card.classList.remove('is-drag-over'));
    card.addEventListener('drop', (e) => {
      e.preventDefault();
      card.classList.remove('is-drag-over');
      const files = [...(e.dataTransfer.files || [])];
      if (files.length) addAttachedFiles(files);
    });

    ta.addEventListener('paste', (e) => {
      const items = [...((e.clipboardData && e.clipboardData.items) || [])];
      const files = items
        .filter(it => it.kind === 'file')
        .map(it => it.getAsFile())
        .filter(Boolean);
      if (files.length) {
        e.preventDefault();
        addAttachedFiles(files);
      }
    });

    const clearPingsBtn = document.getElementById('sidebar-clear-pings-btn');
    if (clearPingsBtn) clearPingsBtn.onclick = () => clearAllPings();

    document.getElementById('attach-btn').onclick = () => document.getElementById('attach-file-input').click();
    document.getElementById('attach-file-input').onchange = (e) => {
      const files = [...(e.target.files || [])];
      e.target.value = '';
      if (files.length) addAttachedFiles(files);
    };
    document.getElementById('attachments-strip').onclick = (e) => {
      const rm = e.target.closest('[data-rm-attach]');
      if (rm) { state.attachments.splice(Number(rm.getAttribute('data-rm-attach')), 1); renderComposer(); }
    };

    document.getElementById('model-picker-btn').onclick = (e) => openModelFlyout(e.currentTarget);
    document.getElementById('composer-view-knob').onclick = () => toggleViewMode();
    document.getElementById('terminal-view-knob').onclick = () => toggleViewMode();
    document.getElementById('offer-author-btn').onclick = () => acceptOrSendOffer(false);

    document.getElementById('composer-action-btn').onclick = () => {
      const s = currentSession();
      if (!s) return;
      if (isSessionWorking(s) && !ta.value.trim() && !state.attachments.length) {
        rpc({ op: 'send', id: s.id, text: '\x03' }).catch(() => {});
      } else {
        submitPrompt(false);
      }
    };

    // Preview strip
    document.getElementById('preview-strip').onclick = (e) => {
      const c = e.target.closest('[data-preview-session]');
      if (c) selectSession(c.getAttribute('data-preview-session'));
    };

    // Empty stage buttons
    document.getElementById('empty-new-agent-btn').onclick = () => openNewAgentWizard();
    document.getElementById('empty-resume-btn').onclick = () => openResumeModal();

    // Terminal interactions
    const termVp = document.getElementById('terminal-viewport');
    termVp.addEventListener('focus', () => { state.termFocused = true; });
    termVp.addEventListener('blur', () => { state.termFocused = false; });
    termVp.addEventListener('mousedown', () => termVp.focus());
    termVp.addEventListener('wheel', (e) => {
      const s = currentSession();
      if (!s || s.viewMode === 'thread') return;
      e.preventDefault();
      state.termScrollAcc += e.deltaY;
      const step = Math.max(12, state.termCellH);
      const lines = Math.trunc(state.termScrollAcc / step);
      if (lines !== 0) {
        state.termScrollAcc -= lines * step;
        rpc({ op: 'scroll', id: s.id, delta: lines }).then(() => refreshRender(s.id)).catch(() => {});
      }
    }, { passive: false });

    termVp.addEventListener('keydown', (e) => {
      const s = currentSession();
      if (!s || s.viewMode === 'thread') return;
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') {
        e.preventDefault();
        openTerminalFind();
        return;
      }
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'c') {
        const sel = window.getSelection();
        if (sel && sel.toString()) return; // allow native copy
      }
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'v') {
        return; // handled by paste event
      }
      // Let global shortcuts pass through
      if (e.ctrlKey && ['k', 'o', 't', ',', 'b', 'j', 'n'].includes(e.key.toLowerCase())) return;
      if (e.ctrlKey && e.shiftKey && e.key.toLowerCase() === 'p') return;

      const seq = encodeTerminalKey(e);
      if (seq !== null) {
        e.preventDefault();
        rpc({ op: 'send', id: s.id, text: seq }).then(() => refreshRender(s.id)).catch(() => {});
      }
    });

    termVp.addEventListener('paste', (e) => {
      const s = currentSession();
      if (!s || s.viewMode === 'thread') return;
      const txt = e.clipboardData ? e.clipboardData.getData('text/plain') : '';
      if (!txt) return;
      e.preventDefault();
      const payload = (state.termFrame && state.termFrame.bracketedPaste) ? `\x1b[200~${txt}\x1b[201~` : txt;
      rpc({ op: 'send', id: s.id, text: payload }).then(() => refreshRender(s.id)).catch(() => {});
    });

    document.getElementById('terminal-scrollback-pill').onclick = () => {
      const s = currentSession();
      if (s) rpc({ op: 'scroll', id: s.id, delta: 100000 }).then(() => refreshRender(s.id)).catch(() => {});
    };

    const tfInp = document.getElementById('term-find-input');
    tfInp.oninput = () => { state.termFindQuery = tfInp.value; if (state.termFrame) renderTerminalFrame(state.termFrame); };
    tfInp.onkeydown = (e) => {
      if (e.key === 'Escape') {
        state.termFindOpen = false;
        document.getElementById('term-find-bar').hidden = true;
        if (state.termFrame) renderTerminalFrame(state.termFrame);
        termVp.focus();
      } else if (e.key === 'Enter' && state.termFindMatches.length) {
        state.termFindIdx = (state.termFindIdx + (e.shiftKey ? -1 : 1) + state.termFindMatches.length) % state.termFindMatches.length;
        if (state.termFrame) renderTerminalFrame(state.termFrame);
      }
    };
    document.getElementById('term-find-prev').onclick = () => {
      if (!state.termFindMatches.length) return;
      state.termFindIdx = (state.termFindIdx - 1 + state.termFindMatches.length) % state.termFindMatches.length;
      if (state.termFrame) renderTerminalFrame(state.termFrame);
    };
    document.getElementById('term-find-next').onclick = () => {
      if (!state.termFindMatches.length) return;
      state.termFindIdx = (state.termFindIdx + 1) % state.termFindMatches.length;
      if (state.termFrame) renderTerminalFrame(state.termFrame);
    };
    document.getElementById('term-find-close').onclick = () => {
      state.termFindOpen = false;
      document.getElementById('term-find-bar').hidden = true;
      if (state.termFrame) renderTerminalFrame(state.termFrame);
    };

    if (window.ResizeObserver) {
      new ResizeObserver(() => syncTerminalSize()).observe(termVp);
    }

    // Dismiss menus/modals on click outside
    document.addEventListener('mousedown', (e) => {
      if (!e.target.closest('#context-menu')) closeContextMenu();
    });
    document.getElementById('modal-backdrop').addEventListener('mousedown', (e) => {
      if (e.target.id === 'modal-backdrop') closeModal();
    });

    // Global Keyboard Shortcuts
    window.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        if (!document.getElementById('popover-layer').hidden) { closeModelFlyout(true); return; }
        if (!document.getElementById('context-menu').hidden) { closeContextMenu(); return; }
        if (state.activeModal) { closeModal(); return; }
      }

      const mod = e.ctrlKey || e.metaKey;
      if (!mod) return;
      const k = e.key.toLowerCase();

      if (e.shiftKey && k === 'p') { e.preventDefault(); openCommandPalette(); return; }
      if (e.shiftKey && k === 't') { e.preventDefault(); reopenClosedSession(); return; }
      if (e.shiftKey && k === 'n') { e.preventDefault(); quickSpawnTerminal(); return; }
      if (!e.shiftKey && e.altKey && k === 'j') { e.preventDefault(); jumpNextAttention(); return; }
      if (!e.shiftKey && !e.altKey && k === 'k') { e.preventDefault(); openSearchModal(); return; }
      if (!e.shiftKey && !e.altKey && k === 'o') { e.preventDefault(); openResumeModal(); return; }
      if (!e.shiftKey && !e.altKey && k === 't') { e.preventDefault(); openNewAgentWizard(); return; }
      if (!e.shiftKey && !e.altKey && k === 'n') { e.preventDefault(); openNewCategoryModal([]); return; }
      if (!e.shiftKey && !e.altKey && k === ',') { e.preventDefault(); openSettingsModal(); return; }
      if (!e.shiftKey && !e.altKey && k === 'b') { e.preventDefault(); saveConfig(c => { c.sidebarVisible = !c.sidebarVisible; }); return; }
      if (!e.shiftKey && !e.altKey && k === 'j') { e.preventDefault(); openModelFlyout(document.getElementById('model-picker-btn')); return; }
      if (!e.shiftKey && (e.key === '=' || e.key === '+')) { e.preventDefault(); saveConfig(c => { c.readingSize = Math.min(24, (c.readingSize || 16) + 1); }); return; }
      if (!e.shiftKey && e.key === '-') { e.preventDefault(); saveConfig(c => { c.readingSize = Math.max(11, (c.readingSize || 16) - 1); }); return; }
      if (!e.shiftKey && e.key === '0') { e.preventDefault(); saveConfig(c => { c.readingSize = 16; }); return; }
      if (!e.shiftKey && /^[1-9]$/.test(e.key)) {
        const target = state.sessions[Number(e.key) - 1];
        if (target) { e.preventDefault(); selectSession(target.id); }
      }
    });
  }

  async function checkDaemonVersion() {
    try {
      const h = await apiGet('/api/health');
      if (h && h.pid) {
        if (state.daemonPid && state.daemonPid !== h.pid) {
          window.location.reload();
          return;
        }
        state.daemonPid = h.pid;
      }
    } catch (_) {}
  }

  async function bootstrap() {
    applyTheme(state.config);
    try {
      const [healthRes, cfgRes, harRes] = await Promise.all([
        apiGet('/api/health').catch(() => null),
        apiGet('/api/config').catch(() => null),
        apiGet('/api/harnesses').catch(() => null),
      ]);
      if (healthRes && healthRes.pid) {
        state.daemonPid = healthRes.pid;
      }
      if (cfgRes && cfgRes.config) {
        state.config = Object.assign({}, state.config, cfgRes.config);
        applyTheme(state.config);
      }
      if (harRes) {
        state.harnesses = harRes.harnesses || [];
        state.sshHosts = harRes.ssh_hosts || harRes.sshHosts || [];
      }
      await refreshSessions();
      const s = currentSession();
      if (s) {
        refreshSlashForSession(s);
        if (s.viewMode === 'thread') await refreshTranscript(s.id);
        else { syncTerminalSize(); await refreshRender(s.id); }
      }
    } catch (_) {}
  }

  function startTimers() {
    setInterval(() => refreshSessions(), 1000);
    setInterval(() => checkDaemonVersion(), 4000);
    setInterval(() => {
      const s = currentSession();
      if (!s) return;
      if (s.viewMode === 'thread') refreshTranscript(s.id);
    }, 650);
    setInterval(() => {
      const s = currentSession();
      if (s && s.viewMode !== 'thread') refreshRender(s.id);
    }, 160);
    setInterval(() => {
      const clk = document.getElementById('live-working-clock');
      if (clk) {
        const started = Number(clk.getAttribute('data-started-ms') || 0);
        const steps = Number(clk.getAttribute('data-steps') || 0);
        if (started > 0) clk.textContent = formatLiveHeadline(started, steps);
      }
    }, 1000);
    setInterval(() => {
      const cur = document.getElementById('terminal-cursor');
      if (cur && !cur.hidden && state.termFocused) {
        state.termBlinkOn = !state.termBlinkOn;
        cur.classList.toggle('blink-off', !state.termBlinkOn);
      } else if (cur) {
        cur.classList.remove('blink-off');
      }
    }, 550);
  }

  wireEvents();
  bootstrap();
  startTimers();
})();

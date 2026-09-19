/* APP_NAME — shared sample data for Phase 0 mockups. Exposes window.APP.
 * Single source of truth for: the 11 action types (PRD §7) with config schemas and output
 * shapes, the 10-step sample Flow (PRD §4.2 exit criterion), last-run events (PRD §6.1
 * addressing), devices (PRD §12), the Flow list, and run history (PRD §11.8).
 * Load with <script src="shared/sample-flow.js"></script>. No dependencies.
 */
(function () {
  'use strict';

  // ---------------------------------------------------------------- icons
  const svg = (inner) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${inner}</svg>`;
  const ICONS = {
    device_event: svg('<path d="M13 2 4 14h7l-1 8 9-12h-7l1-8z"/>'),
    schedule:     svg('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
    webhook:      svg('<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>'),
    http_request: svg('<path d="M7 17 17 7M8 7h9v9"/>'),
    device_action:svg('<path d="M9 18h6M10 21h4M12 3a6 6 0 0 0-4 10.5c.7.6 1 1.4 1 2.2V16h6v-.3c0-.8.3-1.6 1-2.2A6 6 0 0 0 12 3z"/>'),
    condition:    svg('<path d="M6 3v12M18 9a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM6 21a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM18 9a9 9 0 0 1-9 9"/>'),
    transform:    svg('<path d="M16 3h5v5M4 20 21 3M21 16v5h-5M15 15l6 6M4 4l5 5"/>'),
    delay:        svg('<path d="M5 22h14M5 2h14M17 22v-4.2a2 2 0 0 0-.6-1.4L12 12l-4.4 4.4A2 2 0 0 0 7 17.8V22M7 2v4.2a2 2 0 0 0 .6 1.4L12 12l4.4-4.4A2 2 0 0 0 17 6.2V2"/>'),
    store:        svg('<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14c0 1.7 4 3 9 3s9-1.3 9-3V5M3 12c0 1.7 4 3 9 3s9-1.3 9-3"/>'),
    notify:       svg('<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10.3 21a1.9 1.9 0 0 0 3.4 0"/>'),
    send_to_flow: svg('<path d="M3 12h10M9 7l5 5-5 5"/><rect x="15" y="5" width="6" height="14" rx="2"/>'),
    // UI icons
    flow:    svg('<rect x="3" y="3" width="6" height="6" rx="1.5"/><rect x="15" y="15" width="6" height="6" rx="1.5"/><path d="M9 6h4a2 2 0 0 1 2 2v7"/>'),
    device:  svg('<rect x="2" y="4" width="20" height="14" rx="2"/><path d="M8 22h8M12 18v4"/>'),
    data:    svg('<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M3 9h18M3 15h18M9 3v18"/>'),
    run:     svg('<path d="M6 4v16l14-8z"/>'),
    settings:svg('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>'),
    search:  svg('<circle cx="11" cy="11" r="7"/><path d="m21 21-4.3-4.3"/>'),
    check:   svg('<path d="M20 6 9 17l-5-5"/>'),
    x:       svg('<path d="M18 6 6 18M6 6l12 12"/>'),
    alert:   svg('<circle cx="12" cy="12" r="9"/><path d="M12 8v4M12 16h.01"/>'),
    chevron: svg('<path d="m9 18 6-6-6-6"/>'),
    plus:    svg('<path d="M12 5v14M5 12h14"/>'),
  };

  // ---------------------------------------------------------------- categories & types
  const CATEGORIES = {
    trigger: { label: 'Triggers', token: '--cat-trigger' },
    device:  { label: 'Devices',  token: '--cat-device' },
    logic:   { label: 'Logic',    token: '--cat-logic' },
    data:    { label: 'Data',     token: '--cat-data' },
    io:      { label: 'I/O',      token: '--cat-io' },
  };

  // Config field schema: { key, label, type, help?, options?, default?, template? }
  // type: text | template | number | boolean | select | json | device | capability | flow | credential | list | rules | duration
  const COMMON_FIELDS = [
    { key: 'on_error', label: 'On error', type: 'select', options: ['stop', 'continue', 'retry'], default: 'stop', help: 'What happens when this action errors.' },
    { key: 'timeout_seconds', label: 'Timeout', type: 'number', default: 30, unit: 's' },
  ];

  const ACTION_TYPES = {
    device_event: {
      label: 'Device Event', category: 'trigger', kind: 'trigger', icon: ICONS.device_event, ports: ['default'],
      description: 'Starts a Run when a device capability changes or meets a condition.',
      fields: [
        { key: 'device_id', label: 'Device', type: 'device' },
        { key: 'capability', label: 'Capability', type: 'capability' },
        { key: 'condition', label: 'Condition', type: 'select', options: ['changed', 'equals', 'greater_than', 'less_than', 'between', 'crosses_above', 'crosses_below'], default: 'changed' },
        { key: 'value', label: 'Value', type: 'template', help: 'Compared against the new value. Ignored for "changed".' },
        { key: 'debounce_ms', label: 'Debounce', type: 'number', default: 0, unit: 'ms' },
        { key: 'only_if_changed', label: 'Only if changed', type: 'boolean', default: true },
      ],
      outputShape: { device: { id: 'string', name: 'string', room: 'string', type: 'string' }, capability: 'string', value: 'any', previous_value: 'any', changed_at: 'string' },
      summary: c => `${deviceName(c.device_id)} · ${c.capability} ${c.condition}${c.condition !== 'changed' && c.value !== undefined ? ' ' + fmt(c.value) : ''}`,
    },
    schedule: {
      label: 'Schedule', category: 'trigger', kind: 'trigger', icon: ICONS.schedule, ports: ['default'],
      description: 'Starts a Run on a cron, interval, daily time, or solar event.',
      fields: [
        { key: 'mode', label: 'Mode', type: 'select', options: ['cron', 'interval', 'daily_at', 'sunrise', 'sunset'], default: 'daily_at' },
        { key: 'expression', label: 'Expression', type: 'text', help: 'cron: "0 */1 * * *" · interval: "15m" · daily_at: "07:30"' },
        { key: 'offset_minutes', label: 'Offset', type: 'number', default: 0, unit: 'min', help: 'Solar modes only.' },
        { key: 'timezone', label: 'Time zone', type: 'text', default: 'System' },
        { key: 'days_of_week', label: 'Days', type: 'list', options: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] },
        { key: 'catch_up', label: 'Catch up one missed run', type: 'boolean', default: false },
      ],
      outputShape: { scheduled_for: 'string', fired_at: 'string', mode: 'string' },
      summary: c => c.mode === 'sunrise' || c.mode === 'sunset' ? `${c.mode}${c.offset_minutes ? ` ${c.offset_minutes > 0 ? '+' : ''}${c.offset_minutes}m` : ''}` : `${c.mode} · ${c.expression}`,
    },
    webhook: {
      label: 'Webhook', category: 'trigger', kind: 'trigger', icon: ICONS.webhook, ports: ['default'],
      description: 'Starts a Run when an HTTP request hits a local URL.',
      fields: [
        { key: 'path', label: 'Path', type: 'text', help: 'http://127.0.0.1:8642/hooks/<path>' },
        { key: 'secret', label: 'Secret', type: 'credential', help: 'Checked as X-APP_NAME-Secret header or ?secret=' },
        { key: 'methods', label: 'Methods', type: 'list', options: ['POST', 'GET', 'PUT'], default: ['POST'] },
        { key: 'respond_with', label: 'Respond', type: 'select', options: ['202 immediately', 'wait for flow result'], default: '202 immediately' },
      ],
      outputShape: { method: 'string', path: 'string', headers: 'object', query: 'object', body: 'any', received_at: 'string' },
      summary: c => `${(c.methods || ['POST']).join('/')} /hooks/${c.path}`,
    },
    http_request: {
      label: 'HTTP Request', category: 'io', kind: 'action', icon: ICONS.http_request, ports: ['default'],
      description: 'Calls an HTTP endpoint and emits the response.',
      fields: [
        { key: 'method', label: 'Method', type: 'select', options: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD'], default: 'GET' },
        { key: 'url', label: 'URL', type: 'template' },
        { key: 'query', label: 'Query', type: 'json', template: true },
        { key: 'headers', label: 'Headers', type: 'json', template: true },
        { key: 'body', label: 'Body', type: 'json', template: true },
        { key: 'content_type', label: 'Content type', type: 'select', options: ['json', 'form', 'raw'], default: 'json' },
        { key: 'follow_redirects', label: 'Follow redirects', type: 'boolean', default: true },
        { key: 'fail_on_status', label: 'Fail on status', type: 'text', help: 'e.g. 4xx,5xx. Empty = never fail on status.' },
        { key: 'insecure_tls', label: 'Allow insecure TLS', type: 'boolean', default: false, warn: true },
      ],
      outputShape: { status: 'number', headers: 'object', body: 'any', duration_ms: 'number' },
      summary: c => `${c.method} ${shortUrl(c.url)}`,
    },
    device_action: {
      label: 'Device Action', category: 'device', kind: 'action', icon: ICONS.device_action, ports: ['default'],
      description: 'Writes a value to a device capability and verifies it.',
      fields: [
        { key: 'device_id', label: 'Device', type: 'device' },
        { key: 'capability', label: 'Capability', type: 'capability' },
        { key: 'value', label: 'Value', type: 'template' },
        { key: 'transition_ms', label: 'Transition', type: 'number', unit: 'ms', help: 'If the capability supports it.' },
        { key: 'verify', label: 'Verify after write', type: 'boolean', default: true },
      ],
      outputShape: { device: { id: 'string', name: 'string', room: 'string', type: 'string' }, capability: 'string', requested_value: 'any', confirmed_value: 'any', verified: 'boolean', latency_ms: 'number' },
      summary: c => `${deviceName(c.device_id)} · ${c.capability} → ${fmt(c.value)}`,
    },
    condition: {
      label: 'Condition', category: 'logic', kind: 'action', icon: ICONS.condition, ports: ['true', 'false'],
      description: 'Evaluates rules and routes to the true or false port.',
      fields: [
        { key: 'match', label: 'Match', type: 'select', options: ['all', 'any'], default: 'all' },
        { key: 'rules', label: 'Rules', type: 'rules', operators: ['==', '!=', '>', '>=', '<', '<=', 'contains', 'starts_with', 'ends_with', 'matches_regex', 'is_null', 'is_not_null', 'in'] },
      ],
      outputShape: { result: 'boolean', rules: [{ left_value: 'any', right_value: 'any', passed: 'boolean' }] },
      summary: c => `${(c.rules || []).length} rule${(c.rules || []).length === 1 ? '' : 's'} · ${c.match}`,
    },
    transform: {
      label: 'Transform', category: 'data', kind: 'action', icon: ICONS.transform, ports: ['default'],
      description: 'Builds a new JSON event from upstream data.',
      fields: [
        { key: 'mode', label: 'Mode', type: 'select', options: ['build', 'extract', 'pick'], default: 'build' },
        { key: 'template', label: 'Template', type: 'json', template: true, help: 'build: JSON with {{ }} in any string · extract: one expression · pick: list of paths' },
      ],
      outputShape: 'any',
      summary: c => `${c.mode}${c.mode === 'build' && c.template ? ` · ${Object.keys(c.template).length} fields` : ''}`,
    },
    delay: {
      label: 'Delay', category: 'logic', kind: 'action', icon: ICONS.delay, ports: ['default'],
      description: 'Waits before continuing. Does not survive app restart in MVP.',
      fields: [
        { key: 'duration', label: 'Duration', type: 'duration', help: '30s, 5m, 2h, or seconds' },
        { key: 'until', label: 'Until', type: 'template', help: 'ISO-8601 time; alternative to duration.' },
      ],
      outputShape: { delayed_ms: 'number', resumed_at: 'string' },
      summary: c => c.until ? `until ${c.until}` : `${c.duration}`,
    },
    store: {
      label: 'Store', category: 'data', kind: 'action', icon: ICONS.store, ports: ['default'],
      description: 'Writes a row to a local SQLite table.',
      fields: [
        { key: 'table', label: 'Table', type: 'text', help: 'Created on first write.' },
        { key: 'mode', label: 'Mode', type: 'select', options: ['insert', 'upsert'], default: 'insert' },
        { key: 'key_fields', label: 'Key fields', type: 'list', help: 'upsert only' },
        { key: 'row', label: 'Row', type: 'json', template: true },
      ],
      outputShape: { table: 'string', row_id: 'number', inserted_at: 'string' },
      summary: c => `${c.mode} → ${c.table}`,
    },
    notify: {
      label: 'Notify', category: 'io', kind: 'action', icon: ICONS.notify, ports: ['default'],
      description: 'Sends a local macOS notification.',
      fields: [
        { key: 'channel', label: 'Channel', type: 'select', options: ['macos'], default: 'macos' },
        { key: 'title', label: 'Title', type: 'template' },
        { key: 'body', label: 'Body', type: 'template', multiline: true },
        { key: 'sound', label: 'Sound', type: 'select', options: ['default', 'none', 'Glass', 'Ping', 'Submarine'], default: 'default' },
      ],
      outputShape: { channel: 'string', delivered: 'boolean', notification_id: 'string' },
      summary: c => `${c.channel} · “${c.title}”`,
    },
    send_to_flow: {
      label: 'Send to Flow', category: 'logic', kind: 'action', icon: ICONS.send_to_flow, ports: ['default'],
      description: 'Runs another Flow with a payload, waiting for its return or not.',
      fields: [
        { key: 'target_flow', label: 'Target Flow', type: 'flow' },
        { key: 'mode', label: 'Mode', type: 'select', options: ['wait', 'fire_and_forget'], default: 'wait' },
        { key: 'payload', label: 'Payload', type: 'json', template: true },
        { key: 'timeout', label: 'Timeout', type: 'number', default: 30, unit: 's', help: 'wait mode only' },
      ],
      outputShape: { run_id: 'string' },
      summary: c => `${flowName(c.target_flow)} · ${c.mode === 'wait' ? 'wait' : 'fire & forget'}`,
    },
  };
  Object.values(ACTION_TYPES).forEach(t => { if (t.kind === 'action') t.fields = t.fields.concat(COMMON_FIELDS); });

  // ---------------------------------------------------------------- devices (PRD §12)
  // IDs: homekit:<accessory-UUID>:<service-UUID>. Service UUIDs are real HAP types.
  const S = { motion: '00000085-0000-1000-8000-0026BB765291', light: '00000043-0000-1000-8000-0026BB765291', lock: '00000045-0000-1000-8000-0026BB765291',
              contact: '00000080-0000-1000-8000-0026BB765291', temp: '0000008A-0000-1000-8000-0026BB765291', aq: '0000008D-0000-1000-8000-0026BB765291',
              garage: '00000041-0000-1000-8000-0026BB765291', leak: '00000083-0000-1000-8000-0026BB765291', outlet: '00000047-0000-1000-8000-0026BB765291',
              humid: '000000BD-0000-1000-8000-0026BB765291', occ: '00000086-0000-1000-8000-0026BB765291' };
  const acc = n => `6C1E2A7B-4F3D-4C8A-9E21-0000000000${String(n).padStart(2, '0')}`;
  const dev = (n, svc, name, room, type, caps, state, reachable = true, lastSeen = '2026-09-18T19:42:08-05:00') =>
    ({ id: `homekit:${acc(n)}:${svc}`, backend: 'homekit', name, room, type, capabilities: caps, state, reachable, last_seen: lastSeen });

  const DEVICES = [
    dev(1,  S.motion, 'Living Room Motion',   'Living Room', 'sensor',      ['motion', 'battery'],                                   { motion: true, battery: 87 }),
    dev(2,  S.light,  'Living Room Lamp',     'Living Room', 'light',       ['on_off', 'brightness', 'color_temperature'],           { on_off: true, brightness: 60, color_temperature: 2700 }),
    dev(3,  S.temp,   'Living Room Climate',  'Living Room', 'sensor',      ['temperature', 'humidity', 'battery'],                  { temperature: 21.3, humidity: 48, battery: 92 }),
    dev(4,  S.outlet, 'TV Plug',              'Living Room', 'outlet',      ['on_off', 'power_state'],                               { on_off: true, power_state: 'on' }),
    dev(5,  S.lock,   'Front Door',           'Entry',       'lock',        ['lock', 'battery'],                                     { lock: 'secured', battery: 64 }),
    dev(6,  S.contact,'Front Door Contact',   'Entry',       'sensor',      ['contact', 'battery'],                                  { contact: 'closed', battery: 71 }),
    dev(7,  S.motion, 'Hallway Motion',       'Hallway',     'sensor',      ['motion', 'light_level', 'battery'],                    { motion: false, light_level: 12.5, battery: 55 }),
    dev(8,  S.light,  'Kitchen Lights',       'Kitchen',     'light',       ['on_off', 'brightness'],                                { on_off: false, brightness: 0 }),
    dev(9,  S.leak,   'Under-Sink Leak',      'Kitchen',     'sensor',      ['leak', 'battery'],                                     { leak: false, battery: 98 }),
    dev(10, S.light,  'Bedroom Lamp',         'Bedroom',     'light',       ['on_off', 'brightness', 'color_hsb'],                   { on_off: false, brightness: 0, color_hsb: { h: 30, s: 20, b: 0 } }),
    dev(11, S.aq,     'Office Air Monitor',   'Office',      'sensor',      ['air_quality', 'co2', 'temperature', 'humidity'],       { air_quality: 'good', co2: 612, temperature: 22.8, humidity: 41 }),
    dev(12, S.garage, 'Garage Door',          'Garage',      'garage_door', ['target_position', 'current_position', 'contact'],      { target_position: 'closed', current_position: 'closed', contact: 'closed' }),
    dev(13, S.humid,  'Nursery Humidifier',   'Nursery',     'humidifier',  ['on_off', 'humidity', 'custom(000000CA-0000-1000-8000-0026BB765291)'], { on_off: null, humidity: null }, false, '2026-09-16T03:12:44-05:00'),
    dev(14, S.occ,    'Office Occupancy',     'Office',      'sensor',      ['occupancy'],                                           { occupancy: true }),
  ];
  const CAPABILITY_META = {
    on_off: { type: 'boolean' }, brightness: { type: 'number', unit: '%', min: 0, max: 100 }, color_temperature: { type: 'number', unit: 'K' },
    color_hsb: { type: 'object' }, temperature: { type: 'number', unit: '°C' }, humidity: { type: 'number', unit: '%' },
    motion: { type: 'boolean' }, contact: { type: 'enum', values: ['open', 'closed'] }, occupancy: { type: 'boolean' },
    lock: { type: 'enum', values: ['secured', 'unsecured', 'jammed', 'unknown'] }, target_position: { type: 'enum', values: ['open', 'closed'] },
    current_position: { type: 'enum', values: ['open', 'closed', 'opening', 'closing', 'stopped'] }, battery: { type: 'number', unit: '%' },
    power_state: { type: 'enum', values: ['on', 'off'] }, air_quality: { type: 'enum', values: ['excellent', 'good', 'fair', 'inferior', 'poor'] },
    co2: { type: 'number', unit: 'ppm' }, light_level: { type: 'number', unit: 'lux' }, leak: { type: 'boolean' }, smoke: { type: 'boolean' }, button: { type: 'event' },
  };
  const LAMP = DEVICES[1].id, MOTION = DEVICES[0].id, LEAK = DEVICES[8].id;

  // ---------------------------------------------------------------- flows (sidebar)
  const FLOWS = [
    { id: 'f_01', slug: 'evening-motion-lights', name: 'Evening motion lights', description: 'Lights and a weather log when motion is seen after sunset.', enabled: true,  version: 14, tags: ['living-room', 'lights'], last_run: { status: 'running', at: '2026-09-18T19:42:10-05:00' }, updated_at: '2026-09-18T18:20:00-05:00', actions: 10 },
    { id: 'f_02', slug: 'log-sensors-hourly',    name: 'Log sensors hourly',    description: 'Stores every sensor reading once an hour.', enabled: true, version: 6, tags: ['data'], last_run: { status: 'success', at: '2026-09-18T19:00:00-05:00' }, updated_at: '2026-09-10T09:14:00-05:00', actions: 4 },
    { id: 'f_03', slug: 'leak-alert',            name: 'Leak alert',            description: 'Notify immediately if the under-sink sensor trips.', enabled: true, version: 3, tags: ['safety'], last_run: { status: 'never' }, updated_at: '2026-09-02T21:40:00-05:00', actions: 3 },
    { id: 'f_04', slug: 'append-to-sheet',       name: 'Append to sheet',       description: 'Called by other Flows. POSTs a row to the Sheets bridge.', enabled: true, version: 2, tags: ['util'], last_run: { status: 'success', at: '2026-09-18T19:42:12-05:00' }, updated_at: '2026-08-30T12:00:00-05:00', actions: 2 },
    { id: 'f_05', slug: 'away-mode',             name: 'Away mode',             description: 'Locks up and turns everything off when the front door locks after 9pm.', enabled: false, version: 9, tags: ['security'], last_run: { status: 'error', at: '2026-09-15T22:03:00-05:00' }, updated_at: '2026-09-15T22:10:00-05:00', actions: 7 },
  ];

  // ---------------------------------------------------------------- the 10-step sample Flow
  const A = (slug, type, name, x, y, config, extra = {}) =>
    ({ id: `a_${slug}`, slug, type, name, position: { x, y }, config, notes: '', enabled: true, ...extra });

  const FLOW = {
    id: 'f_01', slug: 'evening-motion-lights', name: 'Evening motion lights', description: FLOWS[0].description,
    enabled: true, version: 14, tags: ['living-room', 'lights'], return_action: 'store_reading',
    actions: [
      A('motion_detected', 'device_event',  'Motion detected',   550,  60, { device_id: MOTION, capability: 'motion', condition: 'equals', value: true, debounce_ms: 0, only_if_changed: true }),
      A('after_sunset',    'condition',     'After sunset?',     550, 200, { match: 'all', rules: [
          { left: "{{ now | format_date: 'HH:mm' }}", operator: '>=', right: "{{ env.sunset | format_date: 'HH:mm' }}" },
          { left: '{{ trigger.value }}', operator: '==', right: 'true' } ], on_error: 'stop', timeout_seconds: 5 }),
      A('lamp_on',         'device_action', 'Lamp on',           210, 340, { device_id: LAMP, capability: 'brightness', value: 60, transition_ms: 800, verify: true, on_error: 'retry', retry: { count: 2, backoff: 'exponential' }, timeout_seconds: 10 }),
      A('fetch_weather',   'http_request',  'Fetch weather',     890, 340, { method: 'GET', url: 'https://api.openweathermap.org/data/2.5/weather',
          query: { q: 'Chicago,US', units: 'metric', appid: '{{ credentials.openweather_key }}' }, headers: { Accept: 'application/json' },
          content_type: 'json', follow_redirects: true, fail_on_status: '5xx', insecure_tls: false, on_error: 'stop', timeout_seconds: 10 }),
      A('notify_arrival',  'notify',        'Welcome home',       40, 480, { channel: 'macos', title: 'Welcome home',
          body: 'Living room at {{ lamp_on.confirmed_value }}% · {{ fetch_weather.body.main.temp | round: 0 }}°C outside', sound: 'default', on_error: 'continue', timeout_seconds: 5 },
          { notes: 'fetch_weather is on a sibling branch — reference resolves to null here (grey pill). Kept on purpose to demo the warning.' }),
      A('wait_10m',        'delay',         'Wait 10 minutes',   380, 480, { duration: '10m', on_error: 'stop', timeout_seconds: 900 }),
      A('build_reading',   'transform',     'Build reading',     890, 480, { mode: 'build', template: {
          room: '{{ trigger.device.room }}', motion: '{{ trigger.value }}',
          temperature_c: '{{ fetch_weather.body.main.temp | round: 1 }}', humidity: '{{ fetch_weather.body.main.humidity }}',
          conditions: '{{ fetch_weather.body.weather[0].description }}', observed_at: '{{ now }}' }, on_error: 'stop', timeout_seconds: 5 }),
      A('lamp_off',        'device_action', 'Lamp off',          380, 620, { device_id: LAMP, capability: 'on_off', value: false, verify: true, on_error: 'continue', timeout_seconds: 10 }),
      A('store_reading',   'store',         'Store reading',     890, 620, { table: 'living_room_readings', mode: 'insert', row: '{{ build_reading }}', on_error: 'stop', timeout_seconds: 5 }),
      A('log_to_sheet',    'send_to_flow',  'Log to sheet',      890, 760, { target_flow: 'append-to-sheet', mode: 'fire_and_forget', payload: { row: '{{ build_reading }}', source: '{{ flow.slug }}' }, timeout: 30, on_error: 'continue', timeout_seconds: 30 }),
    ],
    edges: [
      { id: 'e1', from: 'motion_detected', port: 'default', to: 'after_sunset' },
      { id: 'e2', from: 'after_sunset',    port: 'true',    to: 'lamp_on' },
      { id: 'e3', from: 'after_sunset',    port: 'true',    to: 'fetch_weather' },
      { id: 'e4', from: 'lamp_on',         port: 'default', to: 'notify_arrival' },
      { id: 'e5', from: 'lamp_on',         port: 'default', to: 'wait_10m' },
      { id: 'e6', from: 'wait_10m',        port: 'default', to: 'lamp_off' },
      { id: 'e7', from: 'fetch_weather',   port: 'default', to: 'build_reading' },
      { id: 'e8', from: 'build_reading',   port: 'default', to: 'store_reading' },
      { id: 'e9', from: 'store_reading',   port: 'default', to: 'log_to_sheet' },
    ],
  };

  // ---------------------------------------------------------------- last-run events (PRD §7 output shapes)
  const T0 = '2026-09-18T18:51:04-05:00';
  const EVENTS = {
    motion_detected: { device: { id: MOTION, name: 'Living Room Motion', room: 'Living Room', type: 'sensor' }, capability: 'motion', value: true, previous_value: false, changed_at: T0 },
    after_sunset:    { result: true, rules: [ { left_value: '18:51', right_value: '18:58', passed: false }, { left_value: true, right_value: true, passed: true } ] },
    lamp_on:         { device: { id: LAMP, name: 'Living Room Lamp', room: 'Living Room', type: 'light' }, capability: 'brightness', requested_value: 60, confirmed_value: 60, verified: true, latency_ms: 340 },
    fetch_weather:   { status: 200, headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'max-age=600', 'x-request-id': 'b7e1c3d0' },
                       body: { coord: { lon: -87.65, lat: 41.85 }, weather: [ { id: 804, main: 'Clouds', description: 'overcast clouds', icon: '04n' } ],
                               main: { temp: 18.4, feels_like: 17.9, temp_min: 16.7, temp_max: 19.8, pressure: 1016, humidity: 62 },
                               wind: { speed: 4.1, deg: 210 }, sys: { sunrise: 1789906200, sunset: 1789951080 }, name: 'Chicago' }, duration_ms: 212 },
    notify_arrival:  { channel: 'macos', delivered: true, notification_id: 'ntf_01J8Q4Z2' },
    wait_10m:        { delayed_ms: 600000, resumed_at: '2026-09-18T19:01:05-05:00' },
    build_reading:   { room: 'Living Room', motion: true, temperature_c: 18.4, humidity: 62, conditions: 'overcast clouds', observed_at: '2026-09-18T18:51:05-05:00' },
    lamp_off:        { device: { id: LAMP, name: 'Living Room Lamp', room: 'Living Room', type: 'light' }, capability: 'on_off', requested_value: false, confirmed_value: false, verified: true, latency_ms: 298 },
    store_reading:   { table: 'living_room_readings', row_id: 1842, inserted_at: '2026-09-18T18:51:05-05:00' },
    log_to_sheet:    { run_id: 'run_0192_sub_1' },
  };
  // Note: after_sunset rule 1 shows 18:51 < 18:58 (sunset) so "all" would be false; the sample run passed because
  // the real sunset that day was 18:49 — the fixture is intentionally slightly inconsistent so the event viewer
  // has something to inspect. Mockups should render data, not validate it.
  EVENTS.after_sunset.rules[0] = { left_value: '18:51', right_value: '18:49', passed: true };

  const CONTEXT_BASE = {
    flow: { name: FLOW.name, slug: FLOW.slug, run_id: 'run_0192', started_at: T0 },
    now: '2026-09-18T18:51:05-05:00',
    credentials: { openweather_key: '••••••••', sheets_bridge_token: '••••••••' },   // opaque; resolved at send time
    env: { timezone: 'America/Chicago', sunrise: '2026-09-18T06:36:00-05:00', sunset: '2026-09-18T18:49:00-05:00' },
  };

  // ---------------------------------------------------------------- run history (PRD §11.8)
  const ms = (iso, deltaMs) => new Date(new Date(iso).getTime() + deltaMs).toISOString().replace('Z', '-05:00');
  function mkRun(id, status, started, plan, opts = {}) {
    // plan: [slug, status, durationMs, override?]  ordered by start time
    let t = new Date(started).getTime(); const execs = [];
    for (const [slug, st, dur, over] of plan) {
      const startedAt = new Date(t).toISOString(), out = over && over.output !== undefined ? over.output : (st === 'ok' ? EVENTS[slug] : null);
      execs.push({ id: `${id}_${slug}`, action_slug: slug, status: st, attempt: (over && over.attempt) || 1,
        input: upstreamContext(slug, execs, { ...CONTEXT_BASE, flow: { ...CONTEXT_BASE.flow, run_id: id, started_at: started }, now: startedAt }),
        output: out, error: (over && over.error) || null,
        started_at: st === 'pending' ? null : startedAt, finished_at: (st === 'running' || st === 'pending') ? null : new Date(t + dur).toISOString(), duration_ms: (st === 'running' || st === 'pending') ? null : dur });
      if (!opts.parallel) t += dur;
    }
    const finished = status === 'running' ? null : execs.reduce((m, e) => e.finished_at && e.finished_at > m ? e.finished_at : m, started);
    return { id, flow_id: 'f_01', flow_slug: FLOW.slug, flow_version: 14, trigger_action_slug: 'motion_detected', status, started_at: started, finished_at: finished,
      duration_ms: finished ? new Date(finished) - new Date(started) : null, error: opts.error || null, executions: execs };
  }
  function upstreamContext(slug, execs, base) {
    const ctx = { ...base };
    for (const s of upstreamSlugs(FLOW, slug)) { const e = execs.find(x => x.action_slug === s); ctx[s] = e ? e.output : null; }
    ctx.trigger = ctx.motion_detected || null;
    return ctx;
  }
  const RUNS = [
    mkRun('run_0193', 'running', '2026-09-18T19:42:10-05:00', [
      ['motion_detected', 'ok', 3], ['after_sunset', 'ok', 4], ['lamp_on', 'ok', 351], ['fetch_weather', 'ok', 198], ['notify_arrival', 'ok', 22],
      ['build_reading', 'ok', 2], ['wait_10m', 'running', 0], ['store_reading', 'ok', 6], ['log_to_sheet', 'ok', 9], ['lamp_off', 'pending', 0] ]),
    mkRun('run_0192', 'success', T0, [
      ['motion_detected', 'ok', 3], ['after_sunset', 'ok', 4], ['lamp_on', 'ok', 340], ['fetch_weather', 'ok', 212], ['notify_arrival', 'ok', 19],
      ['build_reading', 'ok', 2], ['store_reading', 'ok', 5], ['log_to_sheet', 'ok', 8], ['wait_10m', 'ok', 600000], ['lamp_off', 'ok', 298] ]),
    mkRun('run_0191', 'error', '2026-09-18T17:03:41-05:00', [
      ['motion_detected', 'ok', 2], ['after_sunset', 'ok', 4], ['lamp_on', 'ok', 402],
      ['fetch_weather', 'error', 10004, { attempt: 1, error: { code: 'http_timeout', message: 'Request to api.openweathermap.org timed out after 10s', action: 'fetch_weather' } }],
      ['notify_arrival', 'ok', 21], ['build_reading', 'skipped', 0], ['store_reading', 'skipped', 0], ['log_to_sheet', 'skipped', 0], ['wait_10m', 'ok', 600000], ['lamp_off', 'ok', 310] ],
      { error: { code: 'action_failed', message: 'fetch_weather: http_timeout', action: 'fetch_weather' } }),
    mkRun('run_0190', 'success', '2026-09-18T14:20:12-05:00', [
      ['motion_detected', 'ok', 3], ['after_sunset', 'ok', 3, { output: { result: false, rules: [ { left_value: '14:20', right_value: '18:49', passed: false }, { left_value: true, right_value: true, passed: true } ] } }],
      ['lamp_on', 'skipped', 0], ['fetch_weather', 'skipped', 0], ['notify_arrival', 'skipped', 0], ['wait_10m', 'skipped', 0], ['build_reading', 'skipped', 0], ['lamp_off', 'skipped', 0], ['store_reading', 'skipped', 0], ['log_to_sheet', 'skipped', 0] ]),
    mkRun('run_0189', 'aborted', '2026-09-17T22:10:33-05:00', [
      ['motion_detected', 'ok', 3], ['after_sunset', 'ok', 4], ['lamp_on', 'ok', 377], ['fetch_weather', 'ok', 231], ['notify_arrival', 'ok', 20],
      ['build_reading', 'ok', 2], ['store_reading', 'ok', 5], ['log_to_sheet', 'ok', 7], ['wait_10m', 'aborted', 184000, { error: { code: 'app_restart', message: 'App restarted during Delay; run aborted (MVP: timers are not persisted)', action: 'wait_10m' } }], ['lamp_off', 'skipped', 0] ],
      { error: { code: 'app_restart', message: 'Aborted: app restarted during wait_10m', action: 'wait_10m' } }),
    mkRun('run_0188', 'success', '2026-09-17T20:05:19-05:00', [
      ['motion_detected', 'ok', 2], ['after_sunset', 'ok', 4], ['lamp_on', 'ok', 355], ['fetch_weather', 'ok', 190], ['notify_arrival', 'ok', 18],
      ['build_reading', 'ok', 2], ['store_reading', 'ok', 5], ['log_to_sheet', 'ok', 8], ['wait_10m', 'ok', 600000], ['lamp_off', 'ok', 305] ]),
  ];

  // ---------------------------------------------------------------- helpers
  function deviceName(id) { const d = DEVICES.find(x => x.id === id); return d ? d.name : (id ? 'Unknown device' : 'No device'); }
  function flowName(slug) { const f = FLOWS.find(x => x.slug === slug); return f ? f.name : slug || 'No Flow'; }
  function fmt(v) { return typeof v === 'string' ? v : JSON.stringify(v); }
  function shortUrl(u) { try { const x = new URL(String(u)); return x.host + (x.pathname.length > 1 ? x.pathname : ''); } catch (_) { return String(u || ''); } }
  function typeOf(slug) { return ACTION_TYPES[slug]; }
  function actionBySlug(flow, slug) { return flow.actions.find(a => a.slug === slug); }
  /** Subtitle text for a node (PRD §11.2). */
  function subtitle(action) { const t = ACTION_TYPES[action.type]; try { return t.summary(action.config || {}); } catch (_) { return t.label; } }
  /** Category for a node. */
  function category(action) { return ACTION_TYPES[action.type].category; }
  /** All ancestor slugs on any path into `slug` (nearest first). These are the addressable slugs (PRD §6.1). */
  function upstreamSlugs(flow, slug) {
    const seen = new Set(), queue = [slug], out = [];
    while (queue.length) {
      const cur = queue.shift();
      for (const e of flow.edges) if (e.to === cur && !seen.has(e.from)) { seen.add(e.from); out.push(e.from); queue.push(e.from); }
    }
    return out;
  }
  function downstreamSlugs(flow, slug) {
    const seen = new Set(), queue = [slug], out = [];
    while (queue.length) {
      const cur = queue.shift();
      for (const e of flow.edges) if (e.from === cur && !seen.has(e.to)) { seen.add(e.to); out.push(e.to); queue.push(e.to); }
    }
    return out;
  }
  /** Template context available to `slug` (PRD §6.1), from the last complete run. Sibling branches → null. */
  function templateContext(flow, slug) {
    const ctx = { ...CONTEXT_BASE };
    for (const s of upstreamSlugs(flow, slug)) ctx[s] = EVENTS[s] === undefined ? null : EVENTS[s];
    const trig = flow.actions.find(a => ACTION_TYPES[a.type].kind === 'trigger');
    ctx.trigger = trig ? (EVENTS[trig.slug] || null) : null;
    return ctx;
  }
  /** Flatten an object into [{ path, value, type }] for autocomplete trees. */
  function flatten(obj, prefix = '') {
    const out = [];
    const walk = (v, p) => {
      const t = v === null ? 'null' : Array.isArray(v) ? 'array' : typeof v;
      out.push({ path: p, value: v, type: t });
      if (t === 'object') for (const k of Object.keys(v)) walk(v[k], p ? (/^[a-zA-Z_][\w]*$/.test(k) ? `${p}.${k}` : `${p}["${k}"]`) : k);
      else if (t === 'array') v.forEach((x, i) => walk(x, `${p}[${i}]`));
    };
    if (obj && typeof obj === 'object') for (const k of Object.keys(obj)) walk(obj[k], prefix ? `${prefix}.${k}` : k);
    return out;
  }
  /** Resolve a dotted/bracket path against ctx. Returns undefined when missing. */
  function resolve(ctx, path) {
    const parts = String(path).replace(/\[(\d+)\]/g, '.$1').replace(/\["([^"]+)"\]/g, '.$1').split('.').filter(Boolean);
    let cur = ctx; for (const p of parts) { if (cur == null || typeof cur !== 'object') return undefined; cur = cur[p]; } return cur;
  }
  /** Graph order for Tab navigation: BFS from triggers, then by y/x. */
  function graphOrder(flow) {
    const trig = flow.actions.filter(a => ACTION_TYPES[a.type].kind === 'trigger').map(a => a.slug);
    const seen = new Set(trig), order = [...trig], queue = [...trig];
    while (queue.length) { const cur = queue.shift(); for (const e of flow.edges) if (e.from === cur && !seen.has(e.to)) { seen.add(e.to); order.push(e.to); queue.push(e.to); } }
    flow.actions.filter(a => !seen.has(a.slug)).sort((a, b) => a.position.y - b.position.y || a.position.x - b.position.x).forEach(a => order.push(a.slug));
    return order;
  }
  const fmtTime = iso => new Date(iso).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  const fmtDur = m => m == null ? '—' : m < 1000 ? `${m} ms` : m < 60000 ? `${(m / 1000).toFixed(1)} s` : `${Math.round(m / 60000)} min`;

  // ---------------------------------------------------------------- keyboard map (PRD §11.5) — the mockups render this in ⌘K and menus
  const KEYMAP = [
    ['⌘K', 'Command palette'], ['⌘N', 'New Flow'], ['⌘S', 'Save (bump version + snapshot)'], ['⌘R', 'Run Flow now'],
    ['⌘⇧R', 'Test selected action with last event'], ['⌘E', 'Enable/disable selected'], ['⌘J', 'Toggle run/event drawer'],
    ['⌘1', 'Toggle sidebar'], ['⌘2', 'Toggle inspector'], ['⌘F', 'Find in Flow'], ['⌘⇧F', 'Find across all Flows'],
    ['⌘L', 'Focus name of selected node'], ['↩', 'Open inspector for selected node'], ['⎋', 'Deselect / close'],
    ['⇥ / ⇧⇥', 'Next / previous node'], ['⌘↑ / ⌘↓', 'Jump upstream / downstream'], ['⌘⇧E', 'Export Flow'], ['⌘,', 'Settings'],
    ['⌘A', 'Select all'], ['⌘D', 'Duplicate'], ['⌘C / ⌘V', 'Copy / paste (JSON on clipboard)'], ['⌘Z / ⇧⌘Z', 'Undo / redo'],
    ['⌫', 'Delete (reconnect through)'], ['⇧⌫', 'Delete (keep gap)'], ['⌘+ / ⌘−', 'Zoom in / out'], ['⌘0', 'Fit to screen'], ['⌘⇧0', '100%'],
    ['⇧⌥L', 'Auto-layout'], ['⌘G', 'Group into frame (stretch)'], ['N', 'Sticky note (stretch)'], ['Space+drag', 'Pan'],
  ];

  window.APP = { ICONS, CATEGORIES, ACTION_TYPES, DEVICES, CAPABILITY_META, FLOWS, FLOW, EVENTS, CONTEXT_BASE, RUNS, KEYMAP,
    deviceName, flowName, subtitle, category, typeOf, actionBySlug, upstreamSlugs, downstreamSlugs, templateContext, flatten, resolve, graphOrder, fmtTime, fmtDur, fmt };
})();

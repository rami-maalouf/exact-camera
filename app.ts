import type { Answer, NativeModule, Overlay, Result, Sources } from './app.contract.d.ts';
import { demoCamera, type Send } from './demo.ts';

export const grants = '';
type Camera = Result<'loadCamera'>;
type Setting = Camera['exposure'][number];
type Json = Record<string, unknown>;
type Session = { id: string; token: string; model: string; demo?: Send };
const exposure = [
  ['exposure-program-mode', 'Shoot mode'], ['aperture', 'Aperture'], ['shutter-speed', 'Shutter speed'],
  ['iso', 'ISO'], ['exposure-compensation', 'Brightness'],
];
const video = [
  ['white-balance', 'White balance'], ['focus-mode', 'Focus'],
  ['movie-recording-frame-rate', 'Frame rate'], ['movie-stabilization', 'Stabilization'],
];
const settings = [...exposure, ...video];
const text = (value: unknown) => typeof value === 'string' ? value.trim() : '';
const object = (v: unknown): Json => v && typeof v === 'object' && !Array.isArray(v) ? v as Json : {};
const message = (e: unknown) => e instanceof Error ? e.message : 'Check the USB cable and reconnect the camera.';
const missing = 'USB control needs a build with the Sony camera helper. You can still try the demo.';

function environment(native?: NativeModule | null): Json {
  return native?.available ? native.call({ op: 'environment' }) : {};
}

// keep raw hex for writes. sony can report negative ev as a sign-extended 64-bit number.
function normalize(name: string, value: string) {
  const hex = value.toLowerCase();
  if (!/^0x[0-9a-f]{1,16}$/.test(hex)) return '';
  const digits = name === 'exposure-compensation' ? hex.slice(2).slice(-4) : hex.slice(2);
  return '0x' + digits.replace(/^0+(?=.)/, '');
}

// some bodies enumerate stops from high to low. keep the slider and its buttons in sync.
function stopOrder(name: string, value: string) {
  const code = Number(normalize(name, value));
  if (name === 'exposure-compensation') return code >= 0x8000 ? code - 0x10000 : code;
  if (name === 'iso') return code === 0xffffff ? 0 : code & 0xffffff;
  if (name === 'shutter-speed') {
    const numerator = code >>> 16;
    return numerator ? (code & 0xffff) / numerator : code;
  }
  return code;
}

function displayLabel(name: string, raw: unknown) {
  const label = text(raw);
  if (name === 'aperture') return label.replace(/^F(?=\d)/, 'f/');
  if (name === 'iso') return label === 'ISO AUTO' ? 'Auto' : label.replace(/^ISO (?=\d)/, '');
  if (name === 'focus-mode') return label.replace(/^AF_/, 'AF-');
  if (name === 'white-balance' && label === 'AWB') return 'Auto';
  if (name === 'movie-stabilization' && label === 'OFF') return 'Off';
  if (name === 'exposure-program-mode' && /^(M_Manual|P_Auto|A_AperturePriority|S_ShutterSpeedPriority)$/.test(label)) {
    return label[0];
  }
  return label.replace(/_/g, ' ');
}

function setting(name: string, title: string, raw: unknown): Setting {
  const p = object(raw);
  const current = normalize(name, text(p.current_hex_value ?? p.value));
  const label = displayLabel(name, p.current_formatted ?? p.formatted) || 'Unavailable';
  const options: Setting['choices'] = [];
  const seen = new Set<string>();
  for (const item of Array.isArray(p.available_values) ? p.available_values : []) {
    const o = object(item);
    const value = text(o.hex_value ?? o.value);
    const key = normalize(name, value);
    const display = displayLabel(name, o.formatted);
    if (!key || !display || seen.has(key)) continue;
    seen.add(key);
    options.push({ value, label: display });
  }
  if (['exposure-compensation', 'aperture', 'iso', 'shutter-speed'].includes(name)) {
    options.sort((a, b) => stopOrder(name, a.value) - stopOrder(name, b.value));
  }
  const index = options.findIndex(o => normalize(name, o.value) === current);
  const available = p.writable === true || p.writable === 'true';
  const editable = available && index >= 0 && options.length > 1;
  let hint = '';
  if (!editable && current) {
    if (available) hint = 'No other values available.';
    else if (name === 'shutter-speed') hint = 'Choose S or M in Shoot Mode.';
    else if (name === 'aperture') hint = 'Choose A or M in Shoot Mode.';
    else if (name === 'exposure-compensation') hint = 'In M, use Auto ISO or adjust ISO directly.';
    else hint = 'Set by the camera in this mode.';
  }
  return {
    name, title, label, value: index >= 0 ? options[index].value : '', hint,
    shortcut: editable ? shortcut(name, options) : '',
    choices: editable ? options : [], less: editable && index > 0, more: editable && index < options.length - 1,
  };
}

function shortcut(name: string, choices: Setting['choices']) {
  // the controller identifies auto iso by its code, independent of display language.
  const key = name === 'iso' ? '0xffffff' : name === 'exposure-compensation' ? '0x0' : '';
  return key ? choices.find(c => normalize(name, c.value) === key)?.value ?? '' : '';
}

// hold an absolute selection in place until readback. relative taps depend on the camera's latest value.
export const overlay: Overlay = (source, _args, answer, writes) => {
  if (source !== 'loadCamera') return;
  const camera = answer as Camera;
  let exposure = camera.exposure;
  for (const write of writes) {
    if (write.source !== 'adjust' || write.answered || write.reply?.error) continue;
    const [session, name, target] = write.args;
    if (session !== camera.session || target === '+' || target === '-') continue;
    exposure = exposure.map(row => {
      if (row.name !== name) return row;
      const index = row.choices.findIndex(c => c.value === target);
      if (index < 0) return row;
      return { ...row, ...row.choices[index], less: index > 0, more: index < row.choices.length - 1 };
    });
  }
  if (exposure !== camera.exposure) return { ...camera, exposure } as typeof answer;
};

function cardTime(raw: string) {
  if (!/^\d+$/.test(raw)) return '';
  const seconds = Number(raw);
  if (seconds >= 0xffffffff) return '';
  if (seconds < 60) return seconds + 's left';
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor(seconds / 60) % 60;
  if (hours && !minutes) return hours + 'h left';
  return (hours ? hours + 'h ' : '') + minutes + 'm left';
}

async function request(send: Send, op: string, id = '', name = '', value = '') {
  const r = await send({ op, id, name, value });
  if (r.success !== true) throw new Error(text(r.message) || 'No valid reply from the camera. Reconnect and try again.');
  const reported = text(object(r.camera).id);
  if (reported && id && reported !== id) throw new Error('The camera changed. Please reconnect.');
  return r;
}

function idle(native?: NativeModule | null, message = ''): Camera {
  const env = environment(native);
  return {
    installed: env.installed === true, appleUSB: env.appleUSB === true, message,
    session: '', model: '', battery: '', card: '', status: '', demo: false, exposure: [], video: [],
  };
}

function transport(session: Session, native?: NativeModule | null): Send {
  if (session.demo) return session.demo;
  if (!native?.available) throw new Error(missing);
  return command => native.later(command);
}

let active: Session | undefined;
let sequence = 0;

const sources: Sources = {
  connectCamera: async ([demo, apple], _store, _storage, native) => {
    if (active) return { error: 'Disconnect the current camera first.' };
    if (!demo) {
      const env = environment(native);
      if (env.agent !== false) return { error: env.agent ? 'Camera access is disabled in tests.' : missing };
      if (env.installed !== true || (apple && env.appleUSB !== true)) return { error: missing };
    }
    const session: Session = { token: String(++sequence), id: '', model: '', demo: demo ? demoCamera() : undefined };
    const send = transport(session, native);
    try {
      // explicitly select a driver only for discovery. never replay a failed operation on another driver.
      const discover: Send = apple && !demo ? cmd => send({ ...cmd, driver: 'apple' }) : send;
      const { cameras } = await request(discover, 'list');
      if (!Array.isArray(cameras)) throw new Error('Camera discovery failed. Try reconnecting.');
      if (cameras.length === 0) throw new Error('No camera found. Check the data cable and choose Remote Shoot (PC Remote).');
      if (cameras.length > 1) throw new Error('Connect just the camera you want to adjust.');
      const device = object(cameras[0]);
      session.id = text(device.id);
      session.model = text(device.model);
      if (!session.id || !session.model || device.connectionType !== 'USB') throw new Error('No supported USB camera found.');
      await request(send, 'connect', session.id);
      try {
        const priority = await request(send, 'priority', session.id);
        const key = object(priority.data).setting;
        if (key === 'camera-position') await request(send, 'claim', session.id);
        else if (key !== 'pc-remote') throw new Error('Couldn’t confirm PC Remote control. Reconnect the camera.');
      } catch (e) {
        await request(send, 'disconnect', session.id).catch(() => {});
        throw e;
      }
      active = session;
      return { error: '' };
    } catch (e) { return { error: message(e) }; }
  },
  disconnectCamera: async ([token], _store, _storage, native) => {
    if (!active || token !== active.token) return { error: 'This camera is already disconnected.' };
    const session = active;
    active = undefined;
    try {
      await request(transport(session, native), 'disconnect', session.id);
      return { error: '' };
    } catch { return { error: 'Release wasn’t confirmed. Unplug the USB cable before switching modes.' }; }
  },
  loadCamera: async (_args, _store, _storage, native) => {
    const session = active;
    if (!session) return idle(native);
    try {
      const result = await request(transport(session, native), 'snapshot', session.id);
      if (active !== session) return idle(native);
      const props = object(object(result.data).properties);
      const camera = object(result.camera);
      if (camera.connected !== true || text(camera.id) !== session.id ||
          !settings.some(([name]) => normalize(name, text(object(props[name]).current_hex_value)))) {
        throw new Error('Couldn’t read the camera settings. Check PC Remote and reconnect.');
      }
      const formatted = (key: string) => text(object(props[key]).current_formatted);
      const battery = formatted('battery-remain');
      const rows = ([name, title]: string[]) => setting(name, title, props[name]);
      return {
        session: session.token, model: session.model, installed: !session.demo, appleUSB: false, demo: !!session.demo, message: '',
        battery: /^\d{1,3}%$/.test(battery) && Number(battery.slice(0,-1)) <= 100 ? battery : '',
        card: cardTime(formatted('media-slot1-remaining-time')),
        status: formatted('recording-state') || 'Connected', exposure: exposure.map(rows), video: video.map(rows),
      };
    } catch (e) {
      if (active === session) {
        active = undefined;
        await request(transport(session, native), 'disconnect', session.id).catch(() => {});
      }
      return idle(native, message(e));
    }
  },
  adjust: async ([token, name, target], _store, _storage, native) => {
    const session = active;
    if (!session || token !== session.token) return { error: 'The camera changed. Reconnect before adjusting it.' };
    const def = settings.find(([key]) => key === name);
    if (!def) return { error: 'Unknown setting.' };
    try {
      const send = transport(session, native);
      const latest = await request(send, 'get', session.id, name);
      const p = setting(name, def[1], latest.data);
      if (!p.choices.length) throw new Error(p.hint || 'This setting is unavailable.');
      const index = p.choices.findIndex(o => o.value === p.value);
      const next = target === '+' || target === '-'
        ? p.choices[index + (target === '+' ? 1 : -1)] : p.choices.find(o => o.value === target);
      if (!next || session !== active) throw new Error('That value is no longer available.');
      // the helper waits for readback before acknowledging a write, including queued taps.
      if (next.value !== p.value) await request(send, 'set', session.id, name, next.value);
      return { error: '' };
    } catch (e) { return { error: message(e) }; }
  },
};

export const answer: Answer = (source, args, store, storage, native) => sources[source](args as never, store, storage, native);

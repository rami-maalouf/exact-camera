import type { Answer, Args, Result, Sources } from './app.contract.d.ts';

// The Alpha Camera REST API server (CameraWebApp, built from Sony's Camera Remote SDK) runs on the Mac
// the camera is connected to, on this address. `tools/fake-camera.ts` stands in for it in tests.
export const API = 'http://127.0.0.1:8080';
export const grants = `net.fetch ${API}`;

const OFFLINE = 'The camera server isn’t answering. Start CameraWebApp on this Mac, then try again.';

// The settings in the order a person sets them before a take: exposure first, then picture, then video.
// Each name is the camera server's property name (see its Properties page).
const CATALOG = [
  { name: 'exposure-program-mode', title: 'Mode' },
  { name: 'aperture', title: 'Aperture' },
  { name: 'shutter-speed', title: 'Shutter speed' },
  { name: 'iso', title: 'ISO' },
  { name: 'exposure-compensation', title: 'Brightness (EV)' },
  { name: 'white-balance', title: 'White balance' },
  { name: 'focus-mode', title: 'Focus' },
  { name: 'movie-recording-frame-rate', title: 'Frame rate' },
  { name: 'movie-stabilization', title: 'Stabilization' },
];
const READS = ['battery-remain', 'recording-state', 'media-slot1-remaining-time'];

// Why a setting is locked in the current mode. The camera's dial decides most of these.
function hintFor(name: string): string {
  if (name === 'shutter-speed') return 'Turn the mode dial to M or S to set the shutter speed.';
  if (name === 'aperture') return 'Turn the mode dial to A or M to set the aperture.';
  return 'The camera sets this in its current mode.';
}

type Json = Record<string, any>;
type Call = { ok: true; body: Json } | { ok: false; error: string };

async function call(method: 'GET' | 'PUT' | 'POST' | 'DELETE', path: string, body?: unknown): Promise<Call> {
  let res: Response;
  try {
    res = await fetch(`${API}${path}`, {
      method,
      headers: body === undefined ? {} : { 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
      exactTimeout: 8000,
    } as RequestInit);
  } catch (e) {
    if ((e as { code?: string }).code === 'bake') throw e; // no server at build time
    return { ok: false, error: OFFLINE };
  }
  const json = (await res.json().catch(() => ({}))) as Json;
  if (res.ok && json.success !== false) return { ok: true, body: json };
  return { ok: false, error: typeof json.message === 'string' && json.message !== '' ? json.message : `The camera server answered ${res.status}.` };
}

// Values arrive as text, booleans as true or "true", with stray spaces: normalise them all here.
const text = (v: unknown): string => String(v ?? '').trim();
type Option = { value: string; formatted: string };
type Prop = { value: string; formatted: string; writable: boolean; options: Option[] };
function prop(data: Json): Prop {
  const options: Option[] = Array.isArray(data.available_values)
    ? data.available_values.map((o: Json) => ({ value: text(o.value), formatted: text(o.formatted) }))
    : [];
  return { value: text(data.value), formatted: text(data.formatted), writable: text(data.writable) === 'true', options };
}

// The camera id the app is using. Set when the camera is found, used by every later write.
let activeId = '';
const pathOf = (id: string) => `/api/cameras/${encodeURIComponent(id)}`;

// The camera ignores writes unless the body holds the remote key. Its own default is "camera-position",
// and a body can switch back to it, so the app claims it on every refresh rather than once.
async function claimRemoteKey(id: string): Promise<Call> {
  const key = await call('GET', `${pathOf(id)}/priority-key`);
  const current = key.ok ? text(key.body.data?.setting ?? key.body.data?.value ?? key.body.setting) : '';
  if (current === 'pc-remote') return { ok: true, body: {} };
  return call('PUT', `${pathOf(id)}/priority-key`, { setting: 'pc-remote' });
}

function away(state: string, message: string): Result<'loadCamera'> {
  activeId = '';
  return { state, message, model: '', battery: '', card: '', status: '', settings: [] };
}

async function loadCamera(): Promise<Result<'loadCamera'>> {
  const found = await call('GET', '/api/cameras');
  if (!found.ok) return away(found.error === OFFLINE ? 'offline' : 'error', found.error);
  const list: Json[] = Array.isArray(found.body.cameras) ? found.body.cameras : [];
  const cam = list[0];
  if (!cam) {
    return away('nocamera', 'Turn the camera on and connect it to this Mac with USB. Then press Refresh.');
  }
  activeId = text(cam.id);
  const id = activeId;
  if (cam.connected !== true) {
    const connected = await call('POST', `${pathOf(id)}/connection`, { mode: 'remote' });
    if (!connected.ok) return away('error', connected.error);
  }
  const key = await claimRemoteKey(id);
  if (!key.ok) return away('error', key.error);

  const names = [...CATALOG.map((c) => c.name), ...READS];
  const reads = await Promise.all(names.map((n) => call('GET', `${pathOf(id)}/properties/${encodeURIComponent(n)}`)));
  const byName = new Map(names.map((n, i) => [n, reads[i]] as const));
  const readText = (name: string) => {
    const r = byName.get(name);
    if (!r || !r.ok) return '';
    const p = prop(r.body.data ?? {});
    return p.formatted || p.value;
  };

  const settings = CATALOG.map((c) => {
    const r = byName.get(c.name);
    if (!r || !r.ok) return { name: c.name, title: c.title, label: '—', writable: false, hint: r && !r.ok ? r.error : 'Not available right now.' };
    const p = prop(r.body.data ?? {});
    return {
      name: c.name,
      title: c.title,
      label: p.formatted || p.value || '—',
      writable: p.writable,
      hint: p.writable ? '' : hintFor(c.name),
    };
  });

  return {
    state: 'ready',
    message: '',
    model: text(cam.model),
    battery: readText('battery-remain'),
    card: readText('media-slot1-remaining-time'),
    status: readText('recording-state'),
    settings,
  };
}

// The next or previous value the camera offers for one setting. The list is read at the tap, so a
// mode change made on the dial a moment ago is respected.
async function stepSetting([name, dir]: Args<'stepSetting'>): Promise<Result<'stepSetting'>> {
  if (!activeId) return { ok: false, error: 'The camera isn’t connected. Press Refresh.' };
  const path = `${pathOf(activeId)}/properties/${encodeURIComponent(name)}`;
  const read = await call('GET', path);
  if (!read.ok) return { ok: false, error: read.error };
  const p = prop(read.body.data ?? {});
  if (!p.writable) return { ok: false, error: 'The camera won’t change this in its current mode.' };
  const at = p.options.findIndex((o) => o.value.toLowerCase() === p.value.toLowerCase());
  if (at < 0) return { ok: false, error: 'The camera doesn’t offer that value right now.' };
  const to = at + (dir > 0 ? 1 : -1);
  if (to < 0 || to >= p.options.length) {
    return { ok: false, error: dir > 0 ? 'That’s the highest value.' : 'That’s the lowest value.' };
  }
  const write = await call('PUT', path, { value: p.options[to].value });
  return write.ok ? { ok: true, error: '' } : { ok: false, error: write.error };
}

const sources: Sources = {
  loadCamera: () => loadCamera(),
  stepSetting: (args) => stepSetting(args),
};
export const answer: Answer = (source, args, store, storage, native) =>
  sources[source](args as never, store, storage, native);

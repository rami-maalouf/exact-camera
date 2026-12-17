// A stand-in for CameraWebApp, the Alpha Camera REST API server, for tests and the dev loop without
// the camera. It answers the same routes, with the same rules the real server applies (documented in
// the API's Properties page): a property write needs the priority key on `pc-remote`, a value must be
// one the camera offers, and shutter speed and aperture are writable only in certain dial modes.
// Run it with `bun tools/fake-camera.ts`; `bun exact.mjs test mac` starts it itself.

const HOST = '127.0.0.1';
const PORT = 8080;
const CAMERA = { id: '020000000001', model: 'ZV-E10M2' };

type Json = Record<string, unknown>;
type Opt = { value: string; formatted: string };
type Def = { list?: string[]; ro?: { value: string; formatted: string }; writable?: (mode: string) => boolean };

const APERTURES = ['f/3.5', 'f/4', 'f/4.5', 'f/5', 'f/5.6', 'f/6.3', 'f/7.1', 'f/8', 'f/9', 'f/10', 'f/11', 'f/13', 'f/14', 'f/16', 'f/18', 'f/20', 'f/22'];
const SHUTTERS = ['1/8000', '1/4000', '1/2000', '1/1000', '1/500', '1/250', '1/125', '1/60', '1/30', '1/15', '1/8', '1/4', '1/2'];
const ISOS = ['Auto', '100', '200', '400', '800', '1600', '3200', '6400'];
// Brightness steps of a third of a stop, from -3.0 to +3.0 EV, with 0.0 EV in the middle.
const EVS = Array.from({ length: 19 }, (_, i) => i - 9).map((n) => (n === 0 ? '0.0 EV' : `${n > 0 ? '+' : ''}${(n / 3).toFixed(1)} EV`));

const DEFS: Record<string, Def> = {
  'exposure-program-mode': { list: ['P', 'A', 'S', 'M'] },
  aperture: { list: APERTURES, writable: (m) => m === 'A' || m === 'M' },
  'shutter-speed': { list: SHUTTERS, writable: (m) => m === 'M' || m === 'S' },
  iso: { list: ISOS },
  'exposure-compensation': { list: EVS },
  'white-balance': { list: ['Auto', 'Daylight', 'Shade', 'Cloudy', 'Tungsten', 'Fluorescent'] },
  'focus-mode': { list: ['AF-S', 'AF-C', 'MF'] },
  'movie-recording-frame-rate': { list: ['24p', '25p', '30p', '50p', '60p'] },
  'movie-stabilization': { list: ['Off', 'Standard', 'Active'] },
  'battery-remain': { ro: { value: '0x0055', formatted: '84%' } },
  'recording-state': { ro: { value: '0x0000', formatted: 'Not Recording' } },
  'media-slot1-remaining-time': { ro: { value: '0x0e10', formatted: '1h 00m' } },
};

// The value the camera holds for each list property, as hex: option i is hex(i + 1).
const hex = (n: number) => `0x${n.toString(16).padStart(4, '0')}`;
const optionsOf = (name: string): Opt[] => (DEFS[name].list ?? []).map((f, i) => ({ value: hex(i + 1), formatted: f }));

const state = {
  connected: false,
  key: 'camera-position',
  values: {
    'exposure-program-mode': hex(2), // A
    aperture: hex(5), // f/5.6
    'shutter-speed': hex(7), // 1/125
    iso: hex(2), // 100
    'exposure-compensation': hex(10), // 0.0 EV
    'white-balance': hex(1), // Auto
    'focus-mode': hex(1), // AF-S
    'movie-recording-frame-rate': hex(3), // 30p
    'movie-stabilization': hex(2), // Standard
  } as Record<string, string>,
};

const mode = () => optionsOf('exposure-program-mode').find((o) => o.value === state.values['exposure-program-mode'])?.formatted ?? 'A';

function readProp(name: string): Json | null {
  const def = DEFS[name];
  if (!def) return null;
  if (def.ro) return { property: name, value: def.ro.value, formatted: def.ro.formatted, writable: false, available_values: [] };
  const options = optionsOf(name);
  const current = state.values[name];
  const writable = (def.writable ? def.writable(mode()) : true) && state.key === 'pc-remote';
  return {
    property: name,
    value: current,
    formatted: options.find((o) => o.value === current)?.formatted ?? '',
    writable,
    // Without the remote key the camera offers no list (as the documented priority-key behaviour).
    available_values: state.key === 'pc-remote' ? options : [],
  };
}

const json = (body: Json, status = 200) => Response.json(body, { status });
const refuse = (message: string, status = 400) => json({ success: false, message }, status);
const cameraBody = () => ({ id: CAMERA.id, model: CAMERA.model, connected: state.connected });

async function route(req: Request): Promise<Response> {
  const url = new URL(req.url);
  const parts = url.pathname.split('/').filter(Boolean).map(decodeURIComponent);
  const method = req.method;

  if (method === 'GET' && url.pathname === '/api/server/status') {
    return json({ success: true, server: { version: 'fake', sdkVersion: 'fake', uptime: 1, platform: 'fake' }, cameras: { connected: state.connected ? 1 : 0, discovered: 1 } });
  }
  if (method === 'GET' && url.pathname === '/api/cameras') {
    return json({ success: true, message: '', cameras: [{ id: CAMERA.id, model: CAMERA.model, connectionType: 'USB', connected: state.connected }] });
  }
  if (parts[0] !== 'api' || parts[1] !== 'cameras' || parts[2] !== CAMERA.id) return refuse('No such camera.', 404);

  if (parts[3] === 'connection') {
    if (method === 'POST') {
      state.connected = true;
      return json({ success: true, message: 'Connected.', camera: cameraBody() });
    }
    if (method === 'DELETE') {
      state.connected = false;
      return json({ success: true, message: 'Disconnected.', camera: cameraBody() });
    }
  }

  if (parts[3] === 'priority-key') {
    if (method === 'GET') return json({ success: true, data: { setting: state.key } });
    if (method === 'PUT') {
      const { setting } = (await req.json().catch(() => ({}))) as { setting?: string };
      if (setting !== 'pc-remote' && setting !== 'camera-position') return refuse('Use pc-remote or camera-position.');
      state.key = setting;
      return json({ success: true, data: { setting } });
    }
  }

  if (parts[3] === 'properties' && parts[4]) {
    if (!state.connected) return refuse('Connect the camera first.', 409);
    const name = parts[4];
    if (method === 'GET') {
      const data = readProp(name);
      return data ? json({ success: true, data }) : refuse(`Unknown property ${name}.`, 404);
    }
    if (method === 'PUT') {
      const def = DEFS[name];
      if (!def) return refuse(`Unknown property ${name}.`, 404);
      if (state.key !== 'pc-remote') return refuse('Set the priority key to pc-remote first.');
      if (def.ro) return refuse(`${name} is read-only.`);
      if (def.writable && !def.writable(mode())) return refuse(`${name} can’t be changed in ${mode()} mode.`);
      const { value } = (await req.json().catch(() => ({}))) as { value?: string };
      const wanted = String(value ?? '').trim().toLowerCase();
      const option = optionsOf(name).find((o) => o.value.toLowerCase() === wanted || o.formatted.toLowerCase() === wanted);
      if (!option) return refuse(`The camera doesn’t offer ${value} for ${name}.`);
      state.values[name] = option.value;
      return json({ success: true, message: 'Set.', data: readProp(name) });
    }
  }

  return refuse('Not found.', 404);
}

Bun.serve({ hostname: HOST, port: PORT, fetch: route });
console.log(`fake camera (CameraWebApp stand-in): http://${HOST}:${PORT}`);

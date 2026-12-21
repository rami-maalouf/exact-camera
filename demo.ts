// a fresh movie-mode camera for each explicit demo session. no ports or hardware access.
export type Command = { op: string; id?: string; name?: string; value?: string; driver?: 'apple' };
export type Send = (command: Command) => Promise<Record<string, unknown>>;

const hex = (n: number) => '0x' + (n < 0 ? n + 65536 : n).toString(16);
const stops = [-20, -17, -13, -10, -7, -3, 0, 3, 7, 10, 13, 17, 20];
const labels = (items: string[]) => items.map((formatted, i) => ({ value: hex(i+1), formatted }));
const catalog = {
  'exposure-program-mode': labels(['P', 'A', 'S', 'M']),
  aperture: [35, 40, 45, 50, 56, 63, 71, 80, 90, 100, 110, 130, 140, 160, 180, 200, 220]
    .map(n => ({ value: hex(n * 10), formatted: 'f/' + n / 10 })),
  'shutter-speed': labels(['1/25', '1/30', '1/40', '1/50', '1/60', '1/80', '1/100', '1/125', '1/160', '1/200', '1/250', '1/320', '1/400', '1/500']),
  iso: ['Auto', '100', '125', '160', '200', '250', '320', '400', '500', '640', '800', '1000', '1250', '1600', '2000', '2500', '3200', '4000', '5000', '6400']
    .map(formatted => ({ value: hex(formatted === 'Auto' ? 0xffffff : Number(formatted)), formatted })),
  'exposure-compensation': stops.map(n => ({ value: hex(n * 100), formatted: (n > 0 ? '+' : '') + (n / 10).toFixed(1) + ' EV' })),
  'white-balance': labels(['Auto', 'Daylight', 'Shade', 'Cloudy', 'Tungsten', 'Fluorescent']),
  'focus-mode': labels(['AF-C', 'MF']),
  'movie-recording-frame-rate': labels(['24p', '30p', '60p']),
  'movie-stabilization': labels(['Off', 'Standard', 'Active']),
};

export function demoCamera(): Send {
  const camera = { id: 'demo', model: 'ZV-E10M2', connected: false, connectionType: 'USB' };
  const positions: Record<keyof typeof catalog, number> = {
    'exposure-program-mode': 1, aperture: 4, 'shutter-speed': 4, iso: 1, 'exposure-compensation': 6,
    'white-balance': 0, 'focus-mode': 0, 'movie-recording-frame-rate': 1, 'movie-stabilization': 1,
  };
  const read = (name: keyof typeof catalog) => {
    const mode = positions['exposure-program-mode'];
    const writable = name === 'aperture' ? mode === 1 || mode === 3
      : name === 'shutter-speed' ? mode === 2 || mode === 3
      : name !== 'exposure-compensation' || mode !== 3 || positions.iso === 0;
    const options = catalog[name];
    return { ...options[positions[name]], writable, available_values: options };
  };
  return async ({ op, name, value }) => {
    if (op === 'list') return { success: true, cameras: [camera] };
    if (op === 'connect' || op === 'disconnect') camera.connected = op === 'connect';
    if (!camera.connected && op !== 'disconnect') return { success: false, message: 'Camera is disconnected.' };
    if (op === 'priority') return { success: true, data: { setting: 'pc-remote' } };
    if (op === 'snapshot') {
      const properties: Record<string, unknown> = {
        'battery-remain': { current_formatted: '84%' },
        'media-slot1-remaining-time': { current_formatted: '3600' },
        'recording-state': { current_formatted: 'Not Recording' },
      };
      for (const key of Object.keys(catalog)) {
        const p = read(key as keyof typeof catalog);
        properties[key] = {
          current_hex_value: p.value, current_formatted: p.formatted, writable: p.writable,
          available_values: p.available_values.map(o => ({ hex_value: o.value, formatted: o.formatted })),
        };
      }
      return { success: true, camera, data: { properties } };
    }
    if (name && Object.hasOwn(catalog, name)) {
      const key = name as keyof typeof catalog;
      const data = read(key);
      if (op === 'get') return { success: true, camera, data };
      if (op === 'set') {
        const index = data.available_values.findIndex(o => o.value === value);
        if (index < 0 || !data.writable) return { success: false, message: 'Unavailable in this mode.' };
        positions[key] = index;
      }
    }
    return { success: true, camera };
  };
}

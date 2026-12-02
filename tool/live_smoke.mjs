// End-to-end check against the live Supabase project, through the same
// public API the app uses (publishable key + anonymous users).
//
//   node tool/live_smoke.mjs submit   # 3 agreeing reports + 1 far + 1 invalid
//   (run `select am_run_verification();` in the SQL editor)
//   node tool/live_smoke.mjs check    # the place is now rated
//   node tool/live_smoke.mjs photos   # upload rules + a report with a photo
//   (wait for the worker)
//   node tool/live_smoke.mjs photos-pending   # verified, still private
//   (a moderator approves it in the app)
//   node tool/live_smoke.mjs photos-approved  # now public
//   node tool/live_smoke.mjs moderation       # ordinary users are refused
//
// Reads supabase.env.json (gitignored). Adds reports to "Demo Central Hospital".
import { readFileSync, writeFileSync } from 'node:fs';

const { SUPABASE_URL: url, SUPABASE_KEY: key } = JSON.parse(
  readFileSync(new URL('../supabase.env.json', import.meta.url)),
);
const hospital = { lat: 40.1811, lng: 44.5126 };
const bbox = { p_min_lng: 44.4, p_min_lat: 40.1, p_max_lng: 44.6, p_max_lat: 40.3 };
let failures = 0;

function check(ok, label, detail = '') {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? `: ${detail}` : ''}`);
}

async function rpc(fn, body, token) {
  const res = await fetch(`${url}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: {
      apikey: key,
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : null };
}

async function anonymousUser() {
  const res = await fetch(`${url}/auth/v1/signup`, {
    method: 'POST',
    headers: { apikey: key, 'Content-Type': 'application/json' },
    body: '{}',
  });
  const json = await res.json();
  if (!json.access_token) throw new Error(`anonymous sign-in failed: ${JSON.stringify(json)}`);
  return json.access_token;
}

async function hospitalNode(token) {
  const r = await rpc('am_nodes_geojson', bbox, token);
  return r.body.features.find((f) => f.properties.name === 'Demo Central Hospital');
}

function report(params, device, nodeId) {
  return {
    p_feature: 'entrance',
    p_params: params,
    p_pin_lat: hospital.lat,
    p_pin_lng: hospital.lng,
    p_node_id: nodeId,
    p_device_lat: device.lat,
    p_device_lng: device.lng,
    p_accuracy_m: 8,
  };
}

async function submit() {
  const anonRead = await rpc('am_nodes_geojson', bbox);
  check(anonRead.status === 200 && anonRead.body.features.length >= 4,
    'signed-out visitor can read published places', `${anonRead.body.features?.length} features`);

  const unauth = await rpc('am_submit_report', report({ step_free: true }, hospital, null));
  check(unauth.status !== 200, 'signed-out visitor cannot submit', `HTTP ${unauth.status}`);

  const node = await hospitalNode();
  const values = [
    { door_clear_width_mm: 1000, threshold_height_mm: 10, step_free: true },
    { door_clear_width_mm: 1020, threshold_height_mm: 12, step_free: true },
    { door_clear_width_mm: 990, threshold_height_mm: 11, step_free: true },
  ];
  for (const [i, params] of values.entries()) {
    const token = await anonymousUser();
    // a pin a few metres off must still join the existing place
    const body = report(params, { lat: hospital.lat + 0.0001, lng: hospital.lng }, null);
    body.p_pin_lat += 0.00005;
    const r = await rpc('am_submit_report', body, token);
    check(r.status === 200 && r.body.status === 'accepted' && r.body.node_id === node.id,
      `reporter ${i + 1} accepted and matched to the existing place`, JSON.stringify(r.body));
  }

  const far = await rpc('am_submit_report',
    report({ step_free: false }, { lat: 40.25, lng: 44.6 }, node.id), await anonymousUser());
  check(far.status === 200 && far.body.flag_reason === 'too_far',
    'report from 10 km away is flagged', JSON.stringify(far.body));

  const bad = await rpc('am_submit_report',
    report({ door_clear_width_mm: 99999 }, hospital, node.id), await anonymousUser());
  check(bad.status >= 400 && /plausible range/.test(bad.body?.message ?? ''),
    'implausible measurement is rejected', bad.body?.message);
}

async function verify() {
  const node = await hospitalNode();
  const p = node.properties;
  check(p.rating !== null && p.feature_scores.entrance !== undefined,
    'worker rated the place from consensus',
    `rating ${p.rating} (${p.rating_band}), entrance ${p.feature_scores.entrance}, reporters ${p.reporter_count}`);
  check(p.consensus.entrance?.door_clear_width_mm === 1000,
    'numeric consensus is the median', JSON.stringify(p.consensus.entrance));
}

// ---- photos -------------------------------------------------------------

const jpeg = readFileSync(new URL('../test/fixtures/tiny.jpg', import.meta.url));
const bucket = 'report-photos';

function randomHex() {
  return [...crypto.getRandomValues(new Uint8Array(16))]
    .map((x) => x.toString(16).padStart(2, '0')).join('');
}

/// Tries to delete; returns true when the photo is still there afterwards.
async function remove(token, path) {
  await fetch(`${url}/storage/v1/object/${bucket}`, {
    method: 'DELETE',
    headers: { apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ prefixes: [path] }),
  });
  return true;
}

function userId(token) {
  return JSON.parse(Buffer.from(token.split('.')[1], 'base64url')).sub;
}

async function upload(token, path, body = jpeg, type = 'image/jpeg') {
  const res = await fetch(`${url}/storage/v1/object/${bucket}/${path}`, {
    method: 'POST',
    headers: { apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': type },
    body,
  });
  return res.status;
}

/// Signed URL for a photo, or null when the caller may not see it.
async function sign(path, token) {
  const res = await fetch(`${url}/storage/v1/object/sign/${bucket}/${path}`, {
    method: 'POST',
    headers: {
      apikey: key,
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: JSON.stringify({ expiresIn: 60 }),
  });
  if (res.status !== 200) return null;
  return (await res.json()).signedURL;
}

const agreeing = { door_clear_width_mm: 1000, threshold_height_mm: 11, step_free: true };
const stateFile = new URL('../build/live_smoke_photo.json', import.meta.url);

async function photos() {
  const a = await anonymousUser();
  const b = await anonymousUser();
  const node = await hospitalNode();
  const own = `${randomHex()}.jpg`;

  check(await upload(a, own) === 200, 'reporter uploads a photo with a random name');
  check(await upload(a, `${userId(a)}/named.jpg`) >= 400,
    'names that carry a user id or folder are refused');
  check(await upload(a, `${randomHex()}.txt`, 'hello', 'text/plain') >= 400,
    'non-JPEG files are refused');
  check(await upload(b, own, Buffer.from('other bytes')) >= 400,
    "nobody can overwrite an existing photo");
  check(await remove(a, own) && await sign(own, a) !== null,
    'the uploader cannot delete a photo (so it cannot be swapped later)');

  const foreign = report(agreeing, hospital, node.id);
  foreign.p_photos = [own];
  const stolen = await rpc('am_submit_report', foreign, b);
  check(stolen.status >= 400 && /Photo upload not found/.test(stolen.body?.message ?? ''),
    "a report cannot use someone else's photo", stolen.body?.message);

  const many = report(agreeing, hospital, node.id);
  many.p_photos = [own, own, own, own];
  const tooMany = await rpc('am_submit_report', many, a);
  check(tooMany.status >= 400 && /At most 3 photos/.test(tooMany.body?.message ?? ''),
    'more than 3 photos is refused', tooMany.body?.message);

  const body = report(agreeing, hospital, node.id);
  body.p_photos = [own];
  const ok = await rpc('am_submit_report', body, a);
  check(ok.status === 200 && ok.body.status === 'accepted' && ok.body.photo_count === 1,
    'report with a photo is accepted', JSON.stringify(ok.body));

  check(await sign(own, a) !== null, 'the reporter can see their own photo');
  check(await sign(own, b) === null, 'another user cannot see an unverified photo');
  check(await sign(own) === null, 'a signed-out visitor cannot see an unverified photo');
  const before = await hospitalNode();
  check(!before.properties.photos.includes(own), 'unverified photo is not listed on the place');

  writeFileSync(stateFile, JSON.stringify({ path: own }));
}

/// Before a moderator approves: verified by the worker but still private.
async function photosPending() {
  const { path } = JSON.parse(readFileSync(stateFile));
  const node = await hospitalNode();
  check(!node.properties.photos.includes(path), 'verified photo stays unlisted until a moderator approves it',
    JSON.stringify(node.properties.photos));
  check(await sign(path) === null, 'a signed-out visitor cannot open it yet');
}

/// After a moderator approved it in the app.
async function photosApproved() {
  const { path } = JSON.parse(readFileSync(stateFile));
  const node = await hospitalNode();
  check(node.properties.photos.includes(path), 'approved photo is listed on the place',
    JSON.stringify(node.properties.photos));
  const signed = await sign(path);
  check(signed !== null, 'a signed-out visitor can open the approved photo');
  if (signed) {
    const res = await fetch(`${url}/storage/v1${signed}`);
    const bytes = Buffer.from(await res.arrayBuffer());
    check(res.status === 200 && bytes.equals(jpeg), 'the photo downloads intact', `HTTP ${res.status}`);
  }
}

/// Ordinary users are refused every moderation call.
async function moderation() {
  const user = await anonymousUser();
  const signedOut = await rpc('am_mod_queue', {});
  check(signedOut.status >= 400, 'signed-out visitor cannot read the review queue', `HTTP ${signedOut.status}`);
  const q = await rpc('am_mod_queue', {}, user);
  check(q.status >= 400 && /Moderators only/.test(q.body?.message ?? ''),
    'anonymous reporter cannot read the review queue', q.body?.message);
  const r = await rpc('am_mod_review_photos',
    { p_report_id: '00000000-0000-0000-0000-000000000000', p_seen_at: new Date().toISOString(), p_decision: 'approved' }, user);
  check(r.status >= 400 && /Moderators only/.test(r.body?.message ?? ''),
    'anonymous reporter cannot approve photos', r.body?.message);
  const isMod = await rpc('am_is_moderator', {}, user);
  check(isMod.status === 200 && isMod.body === false, 'anonymous reporter is not a moderator');
}

const mode = process.argv[2];
if (mode === 'submit') await submit();
else if (mode === 'check') await verify();
else if (mode === 'photos') await photos();
else if (mode === 'photos-pending') await photosPending();
else if (mode === 'photos-approved') await photosApproved();
else if (mode === 'moderation') await moderation();
else {
  console.error('usage: node tool/live_smoke.mjs submit|check|photos|photos-pending|photos-approved|moderation');
  process.exit(2);
}
console.log(failures === 0 ? 'all checks passed' : `${failures} check(s) failed`);
process.exit(failures === 0 ? 0 : 1);

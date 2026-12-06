'use strict';
// Cyhub Support — customer support chat server.
//
// Users register and open a private conversation with "support". Support is a
// bot running the Cyhub Support iOS client on a reader device; it drains a
// render queue and previews each interactive card users send. The flag is only
// reachable by executing code inside that client — this server never holds it.
//
// Isolation: a user token can touch only its own conversation, and that
// conversation is with support only — users cannot message each other. The
// support account (created at boot, password logged) drains every user's queue
// and previews their cards; its login token, or the out-of-band AGENT_TOKEN the
// headless reader bot uses, authorizes the agent endpoints. That keeps one team
// from reading another's cards, and keeps the flag off the server entirely.

const express = require('express');
const crypto = require('crypto');
const store = require('./store');

const PORT = parseInt(process.env.PORT || '1337', 10);

// Agent credential for the reader bot. Provided out-of-band on the device; if
// unset we generate an ephemeral one so dev works, and log it once.
const AGENT_TOKEN = process.env.AGENT_TOKEN || crypto.randomBytes(24).toString('hex');
if (!process.env.AGENT_TOKEN) console.log('[dev] AGENT_TOKEN=' + AGENT_TOKEN);

// The one support account. Created at boot with random credentials (username
// and password) printed here once, so only the organizer can log in as support
// and drive the inbox. Env overrides (SUPPORT_USER/SUPPORT_PASSWORD) are
// honored for hand-driven runs. Even a player who logs in as support cannot
// read the flag without executing code in the client — it is never on the
// server.
// Random per-boot credentials (env overrides honored for hand-driven runs).
const SUPPORT_USER = process.env.SUPPORT_USER ||
  ('support_' + crypto.randomBytes(5).toString('hex'));
const SUPPORT_PASSWORD = process.env.SUPPORT_PASSWORD ||
  crypto.randomBytes(12).toString('base64url');
store.createSupportUser(SUPPORT_USER, SUPPORT_PASSWORD);
console.log('[support] login ready — username="' + SUPPORT_USER +
  '" password="' + SUPPORT_PASSWORD + '"');

// Per-user rate limit on messages sent to support (protects the single bot).
const RL_WINDOW_MS = 60 * 1000;
const RL_MAX = 8;
const rl = new Map(); // userId -> [timestamps]
function rateLimited(userId) {
  const now = Date.now();
  const hits = (rl.get(userId) || []).filter(t => now - t < RL_WINDOW_MS);
  if (hits.length >= RL_MAX) { rl.set(userId, hits); return true; }
  hits.push(now); rl.set(userId, hits); return false;
}

const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '256kb' }));

function fail(res, code, msg) { return res.status(code).json({ error: msg }); }

// --- auth middleware --------------------------------------------------
function bearer(req) {
  const h = req.get('authorization') || '';
  const m = /^Bearer\s+(.+)$/.exec(h);
  return m ? m[1] : null;
}
function requireUser(req, res, next) {
  const u = store.userForToken(bearer(req));
  if (!u) return fail(res, 401, 'authentication required');
  req.user = u; next();
}
function requireAgent(req, res, next) {
  // Two ways to be the agent: logged in as the support account (bearer token),
  // or the out-of-band AGENT_TOKEN (x-agent-token header / bearer) the headless
  // reader bot uses.
  const u = store.userForToken(bearer(req));
  if (u && u.role === 'support') { req.user = u; return next(); }
  const tok = req.get('x-agent-token') || bearer(req) || '';
  const a = Buffer.from(tok), b = Buffer.from(AGENT_TOKEN);
  if (a.length === b.length && crypto.timingSafeEqual(a, b)) return next();
  return fail(res, 401, 'agent authentication required');
}

// --- public shape of a message (what a user is allowed to see) --------
function viewMessage(m) {
  const base = { id: m.id, sender: m.sender, type: m.type, createdAt: m.createdAt };
  if (m.type === 'interactive') { base.template = m.template; base.text = m.text; base.animate = m.animate; }
  else base.body = m.body;
  if (m.sender === 'user') { base.viewedAt = m.viewedAt; base.agentStatus = m.agentStatus; }
  return base;
}

// --- auth routes ------------------------------------------------------
app.post('/api/register', (req, res) => {
  try {
    const u = store.createUser(req.body && req.body.username, req.body && req.body.password);
    return res.json({ token: store.issueToken(u.id), username: u.username });
  } catch (e) { return fail(res, 400, e.message); }
});

app.post('/api/login', (req, res) => {
  const u = store.verify(req.body && req.body.username, req.body && req.body.password);
  if (!u) return fail(res, 401, 'invalid credentials');
  return res.json({ token: store.issueToken(u.id), username: u.username });
});

app.get('/api/me', requireUser, (req, res) =>
  res.json({ username: req.user.username, role: req.user.role || 'user' }));

// --- user conversation ------------------------------------------------
// A user has exactly one conversation, and it is with support — there is no
// recipient field and no way to address another user, so all traffic is
// user <-> support only. Support itself has no self-conversation; it works the
// agent endpoints below, not these.
function requirePlainUser(req, res, next) {
  if (req.user.role === 'support')
    return fail(res, 400, 'support uses the agent inbox, not a conversation');
  next();
}

app.get('/api/messages', requireUser, requirePlainUser, (req, res) => {
  const c = store.conversation(req.user.convId);
  res.json({ messages: c.messages.map(viewMessage) });
});

app.post('/api/messages', requireUser, requirePlainUser, (req, res) => {
  if (rateLimited(req.user.id))
    return fail(res, 429, 'slow down — support can only preview so fast');
  try {
    const m = store.appendMessage(req.user.convId, 'user', req.body);
    return res.json({ message: viewMessage(m) });
  } catch (e) { return fail(res, 400, e.message); }
});

// --- agent (reader bot) -----------------------------------------------
app.get('/api/agent/queue', requireAgent, (req, res) => {
  const limit = Math.min(parseInt(req.query.limit || '20', 10) || 20, 50);
  res.json({ jobs: store.queueSnapshot(limit) });
});

app.post('/api/agent/viewed', requireAgent, (req, res) => {
  const m = store.markViewed(req.body && req.body.messageId, req.body && req.body.status);
  if (!m) return fail(res, 404, 'no such message');
  res.json({ ok: true });
});

app.get('/api/agent/conversation/:convId', requireAgent, (req, res) => {
  const c = store.conversation(req.params.convId);
  if (!c) return fail(res, 404, 'no such conversation');
  res.json({ username: c.username, messages: c.messages.map(viewMessage) });
});

// Manual support inbox: conversation list + text replies. Authorized by the
// support login token or AGENT_TOKEN, so the organizer can answer players by
// hand while the reader bot keeps previewing cards.
app.get('/api/agent/conversations', requireAgent, (req, res) => {
  res.json({ conversations: store.listConversations(100) });
});

app.post('/api/agent/reply', requireAgent, (req, res) => {
  const msg = req.body || {};
  const convId = typeof msg.convId === 'string' ? msg.convId : '';
  const body = typeof msg.body === 'string' ? msg.body.trim() : '';
  if (!convId) return fail(res, 400, 'convId required');
  if (!body) return fail(res, 400, 'body required');
  try {
    const m = store.appendMessage(convId, 'support', { type: 'text', body });
    return res.json({ message: viewMessage(m) });
  } catch (e) { return fail(res, 400, e.message); }
});

// --- health -----------------------------------------------------------
// API-only: there is NO web client. The only way in is the iOS app (or the
// HTTP API a player recovers by reversing it). `/` and unknown paths 404 so a
// bare visit to the host reveals nothing about the service.
app.get('/healthz', (_req, res) => res.type('text').send('ok'));

app.listen(PORT, () => console.log('Cyhub Support listening on :' + PORT));

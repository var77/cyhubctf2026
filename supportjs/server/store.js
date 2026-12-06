'use strict';
// Cyhub Support — in-memory data model.
//
// Shared deployment: many registered users, one support agent (a bot running
// the iOS client on the reader device). Each user has exactly one private
// conversation with support. The flag is NOT here — it lives in the agent
// device's Keychain and is only reachable through code execution inside the
// client (that is the whole challenge). This server is just the message broker.
//
// State is process-memory only and resets on restart; that is intended for a
// shared CTF instance.

const crypto = require('crypto');

const MAX_TEXT = 4096;          // max chars in a message body / card text
const MSG_HISTORY = 200;        // messages kept per conversation

const RESERVED = new Set(['support', 'admin', 'system', 'root']);

const users = new Map();        // username -> { id, username, role, pwHash, pwSalt, convId }
const byId = new Map();         // userId -> user
const tokens = new Map();       // bearer token -> userId
const convs = new Map();        // convId -> { id, userId, username, messages: [], seq }
const queue = [];               // pending render jobs: { messageId, convId }

function id(prefix) { return prefix + '_' + crypto.randomBytes(12).toString('hex'); }

function hashPw(pw, salt) {
  return crypto.scryptSync(String(pw), salt, 32).toString('hex');
}

function createUser(username, password) {
  username = String(username || '').trim();
  if (!/^[a-zA-Z0-9_.-]{3,32}$/.test(username))
    throw new Error('username must be 3-32 chars of [a-zA-Z0-9_.-]');
  if (RESERVED.has(username.toLowerCase()))
    throw new Error('username reserved');
  if (typeof password !== 'string' || password.length < 6 || password.length > 128)
    throw new Error('password must be 6-128 chars');
  if (users.has(username.toLowerCase()))
    throw new Error('username taken');

  const salt = crypto.randomBytes(16).toString('hex');
  const u = {
    id: id('u'),
    username,
    role: 'user',
    pwSalt: salt,
    pwHash: hashPw(password, salt),
    convId: id('c'),
  };
  users.set(username.toLowerCase(), u);
  byId.set(u.id, u);
  convs.set(u.convId, { id: u.convId, userId: u.id, username, messages: [], seq: 0 });

  // Support's greeting opens every conversation.
  appendMessage(u.convId, 'support', { type: 'text', body:
    'Hi ' + username + ', this is Cyhub Support. How can we help? ' +
    'Tip: you can send an interactive card and we will preview it on our side.' });
  return u;
}

// The single privileged support account. Created once at boot (index.js) with
// freshly generated credentials printed to the server log (env overrides are
// accepted for hand-driven runs). Support has no self-conversation; it is the
// agent that drains every user's queue and previews their cards. The flag is
// NOT set here — the human/bot logged in as support sets it inside the client
// (Keychain), so the server never holds it.
//
// The username is randomized per boot too, so a player cannot log in as
// support with a guessed/known name (and cannot drain other players' queue).
function createSupportUser(username, password) {
  username = String(username || 'support').trim();
  if (!/^[a-zA-Z0-9_.-]{3,32}$/.test(username))
    throw new Error('support username must be 3-32 chars of [a-zA-Z0-9_.-]');
  const key = username.toLowerCase();
  if (users.has(key)) return users.get(key);
  if (typeof password !== 'string' || password.length < 6)
    throw new Error('support password must be >= 6 chars');
  const salt = crypto.randomBytes(16).toString('hex');
  const u = {
    id: id('u'),
    username,
    role: 'support',
    pwSalt: salt,
    pwHash: hashPw(password, salt),
    convId: null,
  };
  users.set(key, u);
  byId.set(u.id, u);
  RESERVED.add(key);
  return u;
}

function verify(username, password) {
  const u = users.get(String(username || '').toLowerCase());
  if (!u) return null;
  const h = hashPw(password, u.pwSalt);
  // constant-time compare
  const a = Buffer.from(h), b = Buffer.from(u.pwHash);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  return u;
}

function issueToken(userId) {
  const t = id('t');
  tokens.set(t, userId);
  return t;
}

function userForToken(token) {
  const uid = tokens.get(token || '');
  return uid ? byId.get(uid) : null;
}

// --- messages ---------------------------------------------------------
// A validated message object is one of:
//   { type: 'text', body }
//   { type: 'interactive', template: 'animate-text', text, animate }
function validateMessage(m) {
  if (!m || typeof m !== 'object') throw new Error('message required');
  if (m.type === 'text') {
    if (typeof m.body !== 'string' || !m.body.length) throw new Error('body required');
    if (m.body.length > MAX_TEXT) throw new Error('body too long');
    return { type: 'text', body: m.body };
  }
  if (m.type === 'interactive') {
    if (m.template !== 'animate-text') throw new Error('unknown template');
    if (typeof m.text !== 'string' || !m.text.length) throw new Error('text required');
    if (m.text.length > MAX_TEXT) throw new Error('text too long');
    // `text` and `animate` are rendered by the client exactly as sent — the
    // server does not interpret or sanitize card content.
    return { type: 'interactive', template: 'animate-text',
             text: m.text, animate: !!m.animate };
  }
  throw new Error('unknown message type');
}

function appendMessage(convId, sender, msg) {
  const c = convs.get(convId);
  if (!c) throw new Error('no such conversation');
  const entry = Object.assign(
    { id: id('m'), convId, sender, seq: ++c.seq, createdAt: Date.now() },
    validateMessage(msg));
  if (sender === 'user') { entry.viewedAt = null; entry.agentStatus = null; }
  c.messages.push(entry);
  if (c.messages.length > MSG_HISTORY) c.messages.splice(0, c.messages.length - MSG_HISTORY);

  // Only interactive cards are render jobs: the reader bot previews card text
  // (that is where the XSS lives). Plain text messages are stored for the
  // conversation but never enqueued -- otherwise text spam would fill the
  // queue snapshot and starve real cards. (Support's greeting is not enqueued.)
  if (sender === 'user' && entry.type === 'interactive')
    queue.push({ messageId: entry.id, convId });
  return entry;
}

function conversation(convId) { return convs.get(convId); }

// Conversations for the manual support inbox: newest activity first, with a
// short preview and how many user messages are unanswered by support.
function listConversations(limit) {
  const out = [];
  for (const c of convs.values()) {
    const msgs = c.messages;
    const last = msgs.length ? msgs[msgs.length - 1] : null;
    let lastSupport = -1;
    for (let i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].sender === 'support') { lastSupport = i; break; }
    }
    const unread = msgs.slice(lastSupport + 1)
      .filter(m => m.sender === 'user').length;
    out.push({
      convId: c.id,
      username: c.username,
      messageCount: msgs.length,
      unread,
      lastAt: last ? last.createdAt : 0,
      lastSender: last ? last.sender : null,
      lastType: last ? last.type : null,
      lastPreview: last
        ? (last.type === 'interactive' ? '[card] ' + (last.text || '')
                                        : (last.body || ''))
        : '',
    });
  }
  out.sort((a, b) => b.lastAt - a.lastAt);
  return out.slice(0, limit || 100);
}

// --- agent render queue ----------------------------------------------
function queueSnapshot(limit) {
  const out = [];
  for (const job of queue) {
    const c = convs.get(job.convId);
    if (!c) continue;
    const m = c.messages.find(x => x.id === job.messageId);
    if (!m || m.viewedAt) continue;
    out.push({ messageId: m.id, convId: c.id, username: c.username,
               type: m.type, template: m.template || null,
               text: m.type === 'interactive' ? m.text : m.body,
               animate: m.type === 'interactive' ? m.animate : false,
               createdAt: m.createdAt });
    if (out.length >= limit) break;
  }
  return out;
}

function markViewed(messageId, status) {
  for (const c of convs.values()) {
    const m = c.messages.find(x => x.id === messageId);
    if (m) { m.viewedAt = Date.now(); m.agentStatus = status || 'viewed'; return m; }
  }
  return null;
}

module.exports = {
  MAX_TEXT, createUser, createSupportUser, verify, issueToken, userForToken,
  appendMessage, conversation, listConversations, queueSnapshot, markViewed,
};

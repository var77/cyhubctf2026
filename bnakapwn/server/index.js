'use strict';
// Bnakaran — Yerevan rentals board.
//
// The JSON request bodies for the API are normalized by our in-house native
// canonicalizer (sorts keys, strips whitespace, normalizes numbers) before they
// reach a handler — it's wired in as the body parser, not a route. The parsed
// object lands on req.body like any other JSON middleware.
const express = require('express');
const { execSync } = require('child_process');
const path = require('path');
const fs = require('fs');

const canon = require(path.join(__dirname, '..', 'build', 'Release', 'canon.node'));
const listings = require('./listings');

const UI = fs.readFileSync(path.join(__dirname, 'public', 'index.html'));
const app = express();
app.disable('x-powered-by');

// Raw body: the normalizer takes bytes, not a decoded string, so Express must
// hand it the request body untouched. inflate:false — we never decompress
// request bodies, the API is small JSON only.
const rawBody = express.raw({ type: '*/*', limit: '4mb', inflate: false });

// Normalize + parse. canon.canonicalize() returns the canonical JSON for the
// posted bytes; we then JSON.parse that to populate req.body. If the input
// wasn't JSON at all the canonicalizer throws (plain 400). If it canonicalized
// but the result won't re-parse, we echo the normalized bytes back so the
// client can see what the server made of its payload.
function normalize(req, res, next) {
  const raw = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
  if (raw.length === 0) { req.body = {}; return next(); }
  let canonical;
  try {
    canonical = canon.canonicalize(raw.toString('latin1'));
  } catch (e) {
    return res.status(400).type('application/json').send('{"error":"could not parse request body"}\n');
  }
  try {
    req.body = JSON.parse(canonical.toString('latin1'));
  } catch (e) {
    return res.status(400).type('application/json').send(canonical);
  }
  return next();
}

const api = express.Router();

// filter metadata for the UI's facets
api.get('/meta', (_req, res) => {
  res.json({ districts: listings.DISTRICTS, tags: listings.TAGS, count: listings.count() });
});

// search / browse
api.post('/search', rawBody, normalize, (req, res) => {
  res.json(listings.search(req.body));
});

// post a new listing
api.post('/listings', rawBody, normalize, (req, res) => {
  const r = listings.create(req.body);
  if (r.error) return res.status(400).json(r);
  res.status(201).json(r);
});

// one listing
api.get('/listings/:id', (req, res) => {
  const l = listings.get(parseInt(req.params.id, 10));
  if (!l) return res.status(404).json({ error: 'not found' });
  res.json(l);
});

// live server status for the footer, sampled in a short-lived worker process so
// the numbers are the worker's, not the long-running web process's.
const STATS_CMD = 'node ' + path.join(__dirname, 'tools', 'stats.js');
api.get('/stats', (_req, res) => {
  try {
    const out = execSync(STATS_CMD, {
      cwd: __dirname, timeout: 5000, stdio: ['ignore', 'pipe', 'pipe'],
    });
    res.type('text/plain').send(out);
  } catch (e) {
    // bubble the worker's own failure up so a flaky sampler is debuggable
    const err = (e.stderr && e.stderr.toString()) || e.message || '';
    res.status(500).type('text/plain').send('stats worker failed\n$ ' + STATS_CMD + '\n' + err + '\n');
  }
});

app.use('/api', api);

app.get('/', (_req, res) => {
  res.set('Content-Type', 'text/html; charset=utf-8').send(UI);
});

// static web root. Only the vendored deploy artifacts live here; served with
// dotfiles allowed so the prebuilt-module drop is reachable.
app.use(express.static(path.join(__dirname, '..', 'webroot'), { dotfiles: 'allow', index: false }));

const port = process.env.PORT || 1337;
app.listen(port, () => console.log('bnakaran on :' + port));

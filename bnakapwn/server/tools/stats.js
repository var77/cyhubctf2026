'use strict';
// Sampled in a short-lived worker so the figures reflect a fresh process.
const os = require('os');
const m = process.memoryUsage();
process.stdout.write(
  'bnakaran status\n' +
  'uptime ' + Math.floor(os.uptime()) + 's\n' +
  'rss ' + (m.rss >> 20) + 'MiB heap ' + (m.heapUsed >> 20) + '/' + (m.heapTotal >> 20) + 'MiB\n' +
  'load ' + os.loadavg().map((x) => x.toFixed(2)).join(' ') + '\n');

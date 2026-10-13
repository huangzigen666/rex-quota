import readline from 'node:readline';
const rl = readline.createInterface({ input: process.stdin });
let initialized = false;
rl.on('line', line => {
  const msg = JSON.parse(line);
  if (msg.method === 'initialize') {
    process.stdout.write(JSON.stringify({ id: msg.id, result: { userAgent: 'fixture' } }) + '\n');
  } else if (msg.method === 'initialized') initialized = true;
  else if (msg.method === 'account/rateLimits/read' && initialized) {
    const message = JSON.stringify({ id: msg.id, result: { rateLimits: {
      limitId: 'codex', primary: { usedPercent: 73, windowDurationMins: 10080, resetsAt: 2000000000 },
      secondary: { usedPercent: 13, windowDurationMins: 300, resetsAt: 1900000000 }
    } } }) + '\n';
    process.stdout.write(message.slice(0, 30));
    setTimeout(() => process.stdout.write(message.slice(30)), 10);
  } else { process.exit(91); }
});

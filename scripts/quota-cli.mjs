#!/usr/bin/env node
// Entry point for the cross-platform CLI. Keep this file thin: all logic lives
// in quota-cli-lib.mjs so tests can import and inject readers.

import { run } from './quota-cli-lib.mjs';

process.exitCode = await run(process.argv.slice(2));

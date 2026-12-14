// This process always owns a fresh fixture server. No configurable origin or upstream.
const { mock } = require('node:test');
mock.timers.enable({ apis: ['Date'], now: Number(process.env.FIXED_NOW) });
let seed = 29;
Math.random = () => (seed = seed * 16807 % 2147483647) / 2147483647;
require('../server.js');

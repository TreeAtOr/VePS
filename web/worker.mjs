import {run} from './test.mjs';
run(line => postMessage(line)).catch(error => postMessage('FAIL '+error.stack));

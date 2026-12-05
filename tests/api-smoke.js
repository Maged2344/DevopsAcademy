// ============================================================================
// api-smoke.js — local smoke test for the enrollment API
//
// WHAT IT DOES:
//   Sends ONE POST request with sample enrollment data to
//   http://localhost:3000/api/enroll and prints the response status + body.
//
// WHEN TO USE:
//   Quick manual check that the backend's enrollment endpoint works —
//   run it while the backend container is up (it talks directly to the
//   backend's port 3000 INSIDE the stack, e.g. from the server itself):
//     docker exec devopsacademy-backend node /app/test-api.js   (if present)
//   ...or run locally with the backend exposed:
//     node tests/api-smoke.js
//
// NOTE: unlike the Playwright e2e specs, this is a plain Node script —
//       no test framework, no report, just one request and a log line.
// ============================================================================

const http = require('http');

// Sample enrollment payload (kubernetes course, intermediate experience)
const d = JSON.stringify({
  firstName: 'Ahmed',
  lastName: 'Hassan',
  email: 'ahmed@example.com',
  phone: '01112345678',
  course: 'kubernetes',
  experience: 'intermediate',
  message: 'Test from script'
});

// POST /api/enroll on localhost:3000 (the backend container's port)
const r = http.request({
  hostname: 'localhost',
  port: 3000,
  path: '/api/enroll',
  method: 'POST',
  headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(d) }
}, function(res) {
  let b = '';
  res.on('data', function(c) { b += c });
  res.on('end', function() { console.log('Enroll response:', res.statusCode, b) });
});

r.write(d);
r.end();

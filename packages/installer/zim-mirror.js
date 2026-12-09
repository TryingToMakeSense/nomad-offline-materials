// Local mirror for the file NOMAD's stock Kiwix pre-install fetches.
// Serves the packaged ZIM at the exact URL path, with range support.
const https = require('https');
const fs = require('fs');

const FILE = '/srv/www/Crosstalk-Solutions/project-nomad/raw/refs/heads/main/install/wikipedia_en_100_mini_2026-01.zim';
const EXPECTED = '/Crosstalk-Solutions/project-nomad/raw/refs/heads/main/install/wikipedia_en_100_mini_2026-01.zim';

const server = https.createServer(
  {
    key: fs.readFileSync('/srv/pki/github.key'),
    cert: fs.readFileSync('/srv/pki/github.pem'),
  },
  (request, response) => {
    const url = request.url.split('?')[0];
    if (url !== EXPECTED) {
      response.writeHead(404, { 'Content-Type': 'text/plain' });
      response.end('not found');
      return;
    }
    const size = fs.statSync(FILE).size;
    const range = request.headers.range;
    if (range) {
      const match = /bytes=(\d*)-(\d*)/.exec(range);
      let start = match && match[1] ? parseInt(match[1], 10) : 0;
      let end = match && match[2] ? parseInt(match[2], 10) : size - 1;
      if (start >= size) {
        response.writeHead(416, { 'Content-Range': `bytes */${size}` });
        response.end();
        return;
      }
      if (end >= size) end = size - 1;
      response.writeHead(206, {
        'Content-Type': 'application/x-zim',
        'Content-Length': end - start + 1,
        'Content-Range': `bytes ${start}-${end}/${size}`,
        'Accept-Ranges': 'bytes',
      });
      fs.createReadStream(FILE, { start, end }).pipe(response);
      return;
    }
    response.writeHead(200, {
      'Content-Type': 'application/x-zim',
      'Content-Length': size,
      'Accept-Ranges': 'bytes',
    });
    fs.createReadStream(FILE).pipe(response);
  }
);

server.listen(443, '0.0.0.0', () => console.log('zim mirror ready on 443'));

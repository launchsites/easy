#!/usr/bin/env python3
"""Exercise browser reviews over a disposable, local TLS gateway."""

import argparse
import base64
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shlex
import ssl
import struct
import subprocess
import tempfile
import threading


TOKEN = 'synthetic-gateway-media-token'
PHOTO = '/v1/chat/completions'
VOICE = '/v1/audio/transcriptions'
MARKER = b'Private-original-photo-metadata'
ORIGIN = re.compile(r'http://(?:localhost|127\.0\.0\.1):\d+\Z')
PCM = bytes([42]) + bytes(31999)
WAV = struct.pack(
    '<4sI4s4sIHHIIHH4sI', b'RIFF', len(PCM) + 36, b'WAVE', b'fmt ',
    16, 1, 1, 16000, 32000, 2, 16, b'data', len(PCM),
) + PCM


class MediaGateway(ThreadingHTTPServer):
    def __init__(self, cert, key):
        super().__init__(('127.0.0.1', 0), MediaFixture)
        tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        tls.load_cert_chain(cert, key)
        self.socket = tls.wrap_socket(self.socket, server_side=True)
        self.slow_received = threading.Event()
        self.release_slow = threading.Event()
        self.posts = []
        self.preflights = set()
        self.failure = None


class MediaFixture(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def _allowed_origin(self):
        return ORIGIN.fullmatch(self.headers.get('Origin', '')) is not None

    def _cors(self):
        self.send_header('Access-Control-Allow-Origin', self.headers['Origin'])
        self.send_header('Vary', 'Origin')

    def _reply(self, packet, status=200, content_type='application/json'):
        self.send_response(status)
        self._cors()
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(packet)))
        self.end_headers()
        try:
            self.wfile.write(packet)
        except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
            if not self.server.slow_received.is_set():
                raise

    def do_OPTIONS(self):
        if self.path not in (PHOTO, VOICE) or not self._allowed_origin():
            self.send_error(403)
            return
        self.server.preflights.add(self.path)
        self.send_response(204)
        self._cors()
        self.send_header('Access-Control-Allow-Methods', 'POST')
        self.send_header('Access-Control-Allow-Headers', 'Authorization, Content-Type')
        self.end_headers()

    def do_GET(self):
        if self.path != '/slow-upload' or not self._allowed_origin():
            self.send_error(403)
            return
        packet = b'yes' if self.server.slow_received.is_set() else b'no'
        self._reply(packet, content_type='text/plain')

    def do_POST(self):
        if self.path not in (PHOTO, VOICE) or not self._allowed_origin():
            self.send_error(403)
            return
        try:
            assert self.headers.get('Authorization') == f'Bearer {TOKEN}'
            assert self.headers.get('Cookie') is None
            assert self.headers.get('Referer') is None
            length = int(self.headers.get('Content-Length', '0'))
            assert 0 < length <= 1024 * 1024
            data = self.rfile.read(length)
            assert len(data) == length
            assert b'Private meal name' not in data and b'private-meal-id' not in data
            assert b'Private voice draft title' not in data and b'private-voice-id' not in data
            if self.path == PHOTO:
                request = json.loads(data)
                if request['model'] == 'fixture-capture':
                    response = check_capture(request, data)
                    case = 'capture'
                else:
                    response = check_photo(request)
                    case = 'photo'
            else:
                model = check_voice(self.headers['Content-Type'], data)
                case = 'voice' if model == 'fixture-speech' else 'voice-cancelled'
                response = {
                    'text': 'Review the sample outline.',
                    # A token-shaped report may not reduce the fixed WAV quote.
                    'usage': {'prompt_tokens': 0, 'completion_tokens': 0},
                }
            self.server.posts.append(case)
            if case == 'voice-cancelled':
                self.server.slow_received.set()
                self.server.release_slow.wait(timeout=10)
            self._reply(json.dumps(response).encode())
        except (AssertionError, KeyError, TypeError, ValueError) as error:
            self.server.failure = f'{self.path}: {error or "unexpected media envelope"}'
            self._reply(b'{}', status=400)


def check_capture(request, data):
    private = (b'stored-capture-fixture-984137', b'84720131', b'93290493',
               b'unapproved-selected-record', b'Unapproved selected record',
               b'private-category', b'Unapproved category', b'Europe/London')
    assert all(value not in data for value in private)
    messages = request['messages']
    assert [message['role'] for message in messages] == ['system', 'user']
    fields = json.loads(messages[1]['content'])
    assert re.fullmatch('[A-Za-z0-9_-]{22}', fields['captureId'])
    assert fields == {
        'version': 2,
        'captureId': fields['captureId'],
        'sourceRevision': 0,
        'contextRevision': 0,
        'categoryIds': {'work': 'Work'},
        'clauses': [{
            'clause': 0,
            'text': 'Task: Draft the partner update',
            'choices': ['category'],
            'existingKind': 'task',
        }],
    }
    answer = {key: fields[key] for key in (
        'version', 'captureId', 'sourceRevision', 'contextRevision',
    )}
    answer['suggestions'] = [{'clause': 0, 'kind': 'category', 'category': 'work'}]
    return {
        'choices': [{'message': {'content': json.dumps(answer)}}],
        'usage': {'prompt_tokens': 2, 'completion_tokens': 1},
    }


def check_photo(request):
    assert request['model'] == 'fixture-vision'
    messages = request['messages']
    assert [message['role'] for message in messages] == ['system', 'user']
    description, image = messages[1]['content']
    assert description['type'] == 'text' and image['type'] == 'image_url'
    fields = json.loads(description['text'])
    assert set(fields) == {'requestId'}
    assert re.fullmatch('[A-Za-z0-9_-]{22}', fields['requestId'])
    mime, encoded = image['image_url']['url'].split(',', 1)
    assert mime == 'data:image/png;base64'
    png = base64.b64decode(encoded, validate=True)
    assert len(png) <= 384 * 1024 and MARKER not in png
    assert png.startswith(b'\x89PNG\r\n\x1a\n')
    assert struct.unpack_from('>II', png, 16) == (640, 320)
    cursor = 8
    types = []
    while cursor <= len(png) - 12:
        size = struct.unpack_from('>I', png, cursor)[0]
        types.append(png[cursor + 4:cursor + 8])
        cursor += 12 + size
    assert cursor == len(png) and types[0] == b'IHDR' and types[-1] == b'IEND'
    assert set(types) <= {b'IHDR', b'PLTE', b'tRNS', b'IDAT', b'IEND'}
    return {
        'choices': [{'message': {'content': json.dumps({
            'version': 1,
            'requestId': fields['requestId'],
            'candidates': [{'label': 'Rice', 'grams': None}],
        })}}],
        'usage': {'prompt_tokens': 321, 'completion_tokens': 42},
    }


def check_voice(content_type, data):
    header = f'Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n'
    message = BytesParser(policy=policy.default).parsebytes(header.encode() + data)
    assert message.get_content_type() == 'multipart/form-data'
    parts = list(message.iter_parts())
    form = {part.get_param('name', header='content-disposition'): part for part in parts}
    assert len(parts) == 3 and set(form) == {'model', 'response_format', 'file'}
    assert form['file'].get_filename() == 'recording.wav'
    assert form['file'].get_content_type() == 'audio/wav'
    assert form['file'].get_payload(decode=True) == WAV
    assert form['response_format'].get_payload(decode=True) == b'json'
    model = form['model'].get_payload(decode=True).decode('ascii')
    assert model in {'fixture-speech', 'fixture-slow-speech'}
    return model


def chromium_launcher(directory, chromium):
    cert = directory / 'fixture.pem'
    key = directory / 'fixture-key.pem'
    subprocess.run([
        'openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-sha256', '-nodes',
        '-days', '1', '-subj', '/CN=localhost',
        '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1',
        '-keyout', str(key), '-out', str(cert),
    ], check=True, capture_output=True)
    public = subprocess.check_output(['openssl', 'x509', '-in', cert, '-noout', '-pubkey'])
    der = subprocess.check_output(['openssl', 'pkey', '-pubin', '-outform', 'DER'], input=public)
    digest = subprocess.check_output(['openssl', 'dgst', '-sha256', '-binary'], input=der)
    pin = base64.b64encode(digest).decode('ascii')
    command = [chromium, '--no-sandbox', '--disable-dev-shm-usage',
               '--disable-background-networking', f'--ignore-certificate-errors-spki-list={pin}']
    wrapper = directory / 'chromium'
    wrapper.write_text(f'#!/bin/sh\nexec {shlex.join(command)} "$@"\n')
    wrapper.chmod(0o700)
    return wrapper, cert, key


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--flutter', default='flutter')
    parser.add_argument('--chromium', default='chromium')
    args = parser.parse_args()
    repository = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix='easy-browser-media-') as temporary:
        wrapper, cert, key = chromium_launcher(Path(temporary), args.chromium)
        with MediaGateway(cert, key) as gateway:
            worker = threading.Thread(target=gateway.serve_forever, daemon=True)
            worker.start()
            try:
                environment = dict(os.environ, CHROME_EXECUTABLE=str(wrapper))
                address = f'https://127.0.0.1:{gateway.server_port}'
                test = subprocess.run([
                    args.flutter, 'test', '--no-pub', '--platform', 'chrome',
                    '--reporter', 'expanded',
                    f'--dart-define=EASY_TEST_BROWSER_MEDIA_GATEWAY={address}',
                    'test/ai_browser_cloud_media_test.dart',
                ], cwd=repository, env=environment, timeout=300)
                if gateway.failure:
                    raise SystemExit(gateway.failure)
                if test.returncode:
                    raise SystemExit(test.returncode)
                if gateway.preflights != {PHOTO, VOICE} or gateway.posts != [
                    'photo', 'voice', 'voice-cancelled', 'capture',
                ]:
                    raise SystemExit(f'Unexpected fixture requests: {gateway.posts}')
                print('Verified a photo, two WAV requests and an approved capture over TLS. No paid calls.')
            finally:
                gateway.release_slow.set()
                gateway.shutdown()
                worker.join()


if __name__ == '__main__':
    main()

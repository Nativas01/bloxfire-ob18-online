#!/usr/bin/env python3
"""Serve the original BLOX FIRE root index.html to a phone on a private LAN.

Uses only the repository's local Supabase stack. It never links/pushes to a hosted
project, resets a database, writes a service-role key, or creates another HTML.
"""
from __future__ import annotations
import json
import os
from pathlib import Path
import shlex
import socket
import socketserver
import subprocess
import sys
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, urlunsplit
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
PHONE_API_PORT = 54322

def private_ipv4(value: str) -> bool:
    try:
        octets = [int(x) for x in value.split('.')]
        if len(octets) != 4 or any(x < 0 or x > 255 for x in octets):
            return False
        a, b = octets[:2]
        return a == 10 or (a == 192 and b == 168) or (a == 172 and 16 <= b <= 31)
    except (ValueError, TypeError):
        return False

def detect_lan_ip() -> str:
    requested = os.environ.get('BLOXFIRE_LAN_IP', '').strip()
    if requested:
        if not private_ipv4(requested):
            raise SystemExit('BLOXFIRE_LAN_IP precisa ser IPv4 privado (10/8, 172.16/12 ou 192.168/16).')
        return requested
    for target in ('192.168.1.1', '10.0.0.1', '172.16.0.1'):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            sock.connect((target, 9))
            guess = sock.getsockname()[0]
            if private_ipv4(guess):
                return guess
        except OSError:
            pass
        finally:
            sock.close()
    raise SystemExit('Não consegui detectar o IPv4 privado. Rode com BLOXFIRE_LAN_IP=SEU_IP_PRIVADO.')

def status_env() -> dict[str, str]:
    proc = subprocess.run(['supabase', 'status', '--env', '--output-format', 'text'], cwd=ROOT, check=True, text=True, capture_output=True)
    values: dict[str, str] = {}
    for raw in proc.stdout.splitlines():
        if not raw or raw.lstrip().startswith('#') or '=' not in raw:
            continue
        key, value = raw.split('=', 1)
        parsed = shlex.split(value.strip())
        values[key.strip()] = parsed[0] if parsed else ''
    return values

def main() -> None:
    try:
        import psycopg
    except ImportError:
        raise SystemExit('Falta psycopg. Instale com: python -m pip install -r supabase/tests/requirements-phone.txt')
    lan_ip = detect_lan_ip()
    # Start only the local stack; do not link, push, reset, or wipe any database.
    subprocess.run(['supabase', 'start'], cwd=ROOT, check=True)
    subprocess.run(['supabase', 'migration', 'up', '--local'], cwd=ROOT, check=True)
    values = status_env()
    api = values.get('API_URL') or values.get('PROJECT_URL')
    anon = values.get('ANON_KEY') or values.get('PUBLISHABLE_KEY')
    db = values.get('DB_URL') or values.get('DATABASE_URL')
    if not (api and anon and db):
        raise SystemExit('Supabase Local não retornou endpoint, chave publicável e DB_URL.')
    if 'service_role' in anon.lower() or anon.startswith('sb_secret_'):
        raise SystemExit('A chave retornada não é publicável; runtime config não foi gravado.')
    parts = urlsplit(api)
    if parts.scheme != 'http' or parts.hostname not in ('127.0.0.1', 'localhost'):
        raise SystemExit('O CLI retornou um endpoint que não é loopback; parei sem configurar hosts externos.')
    local_api_port = parts.port or 54321
    api_local = urlunsplit((parts.scheme, f'127.0.0.1:{local_api_port}', parts.path or '', '', ''))
    api_lan = f'http://{lan_ip}:{PHONE_API_PORT}'
    # Apply V2 seed config only; never perform a destructive local database reset.
    with psycopg.connect(db, autocommit=True) as connection:
        connection.execute((ROOT / 'supabase/seed.sql').read_text(encoding='utf-8'), prepare=False)
    # Verify the local API, then expose a raw TCP relay bound only to the host's private Wi-Fi IP.
    try:
        with urlopen(api_local.rstrip('/') + '/auth/v1/health', timeout=4) as response:
            if response.status >= 500:
                raise RuntimeError(f'health status {response.status}')
    except Exception as error:
        raise SystemExit(f'Supabase Local não respondeu em loopback ({error}); interrompi antes de servir o jogo.')
    class RelayHandler(socketserver.BaseRequestHandler):
        def handle(self):
            try:
                upstream = socket.create_connection(('127.0.0.1', local_api_port), timeout=5)
                self.request.settimeout(None); upstream.settimeout(None)
                def pipe(source, destination):
                    try:
                        while True:
                            chunk = source.recv(65536)
                            if not chunk: break
                            destination.sendall(chunk)
                    except OSError:
                        pass
                    finally:
                        try: destination.shutdown(socket.SHUT_WR)
                        except OSError: pass
                a = threading.Thread(target=pipe, args=(self.request, upstream), daemon=True)
                b = threading.Thread(target=pipe, args=(upstream, self.request), daemon=True)
                a.start(); b.start(); a.join(); b.join(); upstream.close()
            except OSError:
                return
    class LanRelayServer(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True
    try:
        relay = LanRelayServer((lan_ip, PHONE_API_PORT), RelayHandler)
    except OSError as error:
        raise SystemExit(f'Não consegui abrir o proxy LAN restrito em {lan_ip}:{PHONE_API_PORT}: {error}')
    threading.Thread(target=relay.serve_forever, daemon=True).start()
    try:
        with urlopen(api_lan + '/auth/v1/health', timeout=4) as response:
            if response.status >= 500: raise RuntimeError(f'health status {response.status}')
    except Exception as error:
        relay.shutdown(); relay.server_close()
        raise SystemExit(f'Proxy local não respondeu pela interface LAN {lan_ip}:{PHONE_API_PORT} ({error}); confira firewall da rede privada.')
    runtime = (
        '/* GENERATED LOCAL ONLY by tools/start_phone_test.py; ignored by git. */\n'
        f'window.__BLOXFIRE_LOCAL_SUPABASE_URL = {json.dumps(api_lan)};\n'
        f'window.__BLOXFIRE_LOCAL_ASSET_ORIGIN = {json.dumps("http://" + lan_ip + ":3000")};\n'
        f'window.__BLOXFIRE_LOCAL_ANON_KEY = {json.dumps(anon)};\n'
        'window.__BLOXFIRE_PERSISTENCE_V2_ENABLED = true;\n'
    )
    (ROOT / 'local-config.runtime.js').write_text(runtime, encoding='utf-8')
    os.chdir(ROOT)
    class RootHandler(SimpleHTTPRequestHandler):
        SAFE = {'/', '/index.html', '/local-config.runtime.js', '/local-config.js', '/local-network-guard.js'}
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(ROOT), **kwargs)
        def do_GET(self):
            if self.path.split('?', 1)[0] not in self.SAFE:
                self.send_error(404); return
            super().do_GET()
        def do_HEAD(self):
            if self.path.split('?', 1)[0] not in self.SAFE:
                self.send_error(404); return
            super().do_HEAD()
    server = ThreadingHTTPServer((lan_ip, 3000), RootHandler)
    print('\nBLOX FIRE ORIGINAL pronto na rede local:', flush=True)
    print(f'  Jogo: http://{lan_ip}:3000/  (abre index.html da raiz)', flush=True)
    print(f'  Supabase Local: {api_lan}', flush=True)
    print('Mantenha computador e celular na mesma Wi-Fi. Pare com Ctrl+C. Não publique esta configuração.', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print('\nServidor web encerrado.', flush=True)
    finally:
        server.server_close()
        relay.shutdown(); relay.server_close()
        (ROOT / 'local-config.runtime.js').unlink(missing_ok=True)

if __name__ == '__main__':
    main()

# Easy sync mailbox

The mailbox handles the encrypted change files and progress receipts that two paired Easy installations exchange. Use it on a private network behind an HTTPS reverse proxy you control. Easy checks the configured hostname and certificate using system trust. Each device also needs its own mailbox access token and the existing Easy pairing approval.

## Start a private mailbox

For a Compose deployment, run these commands from this directory. Set `EASY_MAILBOX_UID` and `EASY_MAILBOX_GID` to the numeric owner of `data` if it differs from the Compose defaults.

```sh
mkdir -m 700 -p data
docker compose run --rm mailbox init
docker compose run --rm mailbox pair
docker compose up -d
```

The service publishes port 8783 on the host loopback address. Configure your existing HTTPS reverse proxy to forward to `http://127.0.0.1:8783`. Use a private or VPN-facing endpoint and a certificate trusted by the paired devices. An endpoint prefix such as `https://sync.example.org/easy` works when the proxy strips `/easy` as it forwards the request. Keep the proxy from rewriting or redirecting the mailbox routes.

For a host without Compose, use Python 3.11 or newer with SQLite 3.37 or newer. Install the pinned requirements in a virtual environment and use the same commands through Python.

```sh
python -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python easy_mailbox.py --database data/mailbox.sqlite3 init
.venv/bin/python easy_mailbox.py --database data/mailbox.sqlite3 pair
.venv/bin/python easy_mailbox.py --database data/mailbox.sqlite3 serve
```

The Python command binds to `127.0.0.1:8783` by default. If using TLS on the service itself, supply both `--tls-cert` and `--tls-key` to `serve`.

## Exchange changes

Pair the two Easy installations in **Settings → Manual sync**. On desktop or in an approved HTTPS browser, open the paired device and tap **Choose mailbox**. Enter the same HTTPS endpoint, with the Device A token on one installation and the Device B token on the other. The settings stay available while that device screen is open.

The sender chooses and stages records, then taps **Send to mailbox**. The recipient taps **Open from mailbox**, reviews the bundle, and saves it to the journal. Applying selected records or choosing **Finish mailbox review** publishes authenticated journal progress. The next send advances only when that progress covers its previous bundle. A recipient can reopen a previously saved bundle after a failed or interrupted receipt.

## Allow an HTTPS browser origin

Cross-origin browser access is off by default. Add `--allow-origin` to the service command for each HTTPS site running your Easy client. Use the origin shown by **Choose mailbox**, including a nondefault port if present. An origin consists of the scheme and host with an optional port.

```sh
.venv/bin/python easy_mailbox.py --database data/mailbox.sqlite3 \
  serve --allow-origin https://easy.example.org
```

With Compose, use a local override for the `mailbox` service command.

```yaml
services:
  mailbox:
    command: ["serve", "--host", "0.0.0.0", "--allow-origin", "https://easy.example.org"]
```

Keep the operator's HTTPS proxy forwarding `OPTIONS`, `GET` and `PUT` along with the authorization and conditional request headers. Preserve the response ETag and CORS headers, and serve the encrypted bytes without transformation. Browser requests use the configured token and omit ambient cookies, cached responses and referrers.

## Operate and recover

Each mailbox has two directions, with one bounded change bundle and one progress receipt per direction. Requests are authenticated with scoped tokens, and the SQLite database stores token hashes. Bundle contents and receipts remain encrypted. The existing bundle header includes workspace and device fingerprints. The companion leaves the bundle format intact and disables request logging.

`GET /health` returns readiness without record metadata. The service limits authenticated requests to 120 per token per minute and allows up to 128 mailboxes. Grant rotation and revocation take effect when committed and preserve already received journals and workspace records. Replace `MAILBOX_ID` with the identifier printed by `pair`.

```sh
docker compose run --rm mailbox revoke MAILBOX_ID a
docker compose run --rm mailbox rotate MAILBOX_ID a
```

Keep local Easy workspace backups and the installation's protected sync state. The relay is a delivery buffer. If it is lost, create a new mailbox, give both devices new tokens, and open reviewed bundles again. The journal recognizes deliveries it has already saved. If a device loses its identity or journal, recover that installation separately before attempting its old pairing.

## Verify

Run the companion tests from the repository root. The native Flutter suite uses disposable loopback TLS certificates.

```sh
python -m unittest discover -s service/sync_mailbox -v
flutter test test/sync_mailbox_test.dart
```

With Chromium, Playwright for Python and OpenSSL available, the browser harness verifies the actual companion from two disposable HTTPS origins.

```sh
python tool/benchmark/browser_sync_mailbox.py
```

# Transmission for Noctalia

Monitor download and upload rates from the Noctalia bar. Open the panel to search your torrent queue, add magnet links, and pause, resume, or remove torrents.

![Preview of the Transmission panel with sample torrents](thumbnail.webp)

## Plugin

The manifest ID is `rigerc/transmission`.

- `status` shows aggregate transfer rates and opens the panel on click.
- `torrents` shows the queue and its management controls.
- `sync` polls the configured server and sends torrent actions.

## Requirements

- Noctalia 5.5.0 or newer with plugin API 47 support.
- A reachable Transmission 4.0 or 4.1 server with RPC enabled.

## Setup

Register this repository as a plugin source, then enable Transmission. See the [source installation instructions](../README.md#install-from-an-unpacked-directory-instead).

```sh
noctalia msg plugins enable rigerc/transmission
```

Open the Transmission plugin settings and enter the full **RPC URL**, for example `http://127.0.0.1:9091/transmission/rpc`. Use the endpoint's actual port and path, including any reverse-proxy prefix. For a remote server, use HTTPS with a valid certificate. Enter a username and password in their own settings if the endpoint uses HTTP Basic authentication.

## Usage

Add the Transmission widget in **Settings → Bar** and click it, or open the panel directly:

```sh
noctalia msg panel-toggle rigerc/transmission:torrents
```

Search by torrent name, combine search with a status filter, or change the sort order. Use **Previous page** and **Next page** to browse longer queues. Use **Refresh** to fetch the current queue. **Add magnet** uses the server's default download directory and start behavior. **Remove** asks for confirmation and keeps downloaded files on the server.

## Settings

| Setting | Use |
| --- | --- |
| RPC URL | Full `http://` or `https://` RPC endpoint. Leave blank until you choose a server. |
| Username and password | Optional Basic authentication credentials. Enter them separately from the URL. |
| Refresh interval | Queue polling interval while the panel is open, from 2 to 60 seconds. The default is 10 seconds. The bar summary refreshes separately every 15 seconds. |
| Refresh on open | Request a fresh torrent list each time the panel is opened. Enabled by default. When disabled, the first automatic refresh waits one refresh interval. |
| Debug logging | Write verbose `[transmission:*]` diagnostic lines to the Noctalia log: phase changes, RPC requests and outcomes, backoffs, and torrent command results. Log lines never include credentials or magnet links. |

Use `noctalia config export --credentials omit` when sharing your Noctalia configuration. The export omits the Transmission username and password marked as secret settings.

## Connection troubleshooting

- **Authentication failed** — Check the username and password in the plugin settings.
- **Access denied** — Check Transmission's RPC access rules and the proxy's access policy.
- **Wrong RPC path or redirect** — Enter the final RPC URL, including the scheme, port, and path. The plugin requires a direct response from that URL.
- **Session handshake failed** — Configure the reverse proxy to pass through Transmission's HTTP 409 status and original response body. The plugin reads the `X-Transmission-Session-Id` token from a code element in that body, so a proxy-generated 409 error page breaks the handshake.
- **Connection lost** — Check that the server is running and reachable. If the panel shows a stale queue, refresh it before sending torrent actions. When connected, the panel header names the specific failure (authentication, unsupported version, …).
- **Server too old** — Transmission 4.0 (RPC 17) or newer is required. Older servers are refused with a clear message under the Disconnected header instead of confusing protocol errors.

## Disable locally

```sh
noctalia msg plugins disable rigerc/transmission
```

Disabling the plugin stops its polling and desktop controls. Completed torrent actions remain on the Transmission server.

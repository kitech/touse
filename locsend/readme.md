# locsend (C3)

Pure C3 implementation of core LocalSend v2 protocol (interop-oriented).

## Scope (implemented core)

- Device identity/info (`alias`, `version`, `deviceModel`, `deviceType`, `fingerprint`, `port`, `protocol`, `download`)
- Auto self-signed certificate + private key generation/loading (OpenSSL FFI), fingerprint = SHA-256(DER cert) hex
- UDP multicast discovery on `224.0.0.167:53317` (announce/response, ignores self fingerprint)
- HTTP(S) server on same port with TLS/HTTP first-byte sniff (`0x16`) for LocalSend default HTTPS compatibility
- Endpoints:
  - `GET /api/localsend/v2/info` (+ v1 compat)
  - `POST /api/localsend/v2/register` (+ v1 compat)
  - `POST /api/localsend/v2/prepare-upload`
  - `POST /api/localsend/v2/upload?sessionId=...&fileId=...&token=...`
  - `POST /api/localsend/v2/cancel?sessionId=...`
- Client (uses official C3 `curl.c3l` binding): `info`, `register`, `send_prepare`, `send_upload`, `cancel`, `send_files`
- Session/token checks, safe filename/path sanitation, `.part` staging + SHA-256 verify + atomic move, basic limits/timeouts
- JSON via C3 stdlib `std::encoding::json` (no custom JSON implementation)

## Not implemented (TODO)

- Reverse download API: `POST/GET /api/localsend/v2/prepare-download`, `GET /api/localsend/v2/download` (and browser receive page). Marked TODO only.

## Build

Requires `c3c`, system `libcurl`, `libssl`, `libcrypto`.

```sh
c3c build
c3c build locsend_recv
c3c build locsend_send
c3c build locsend_discover
c3c test
```

## Notes

- Pure C3 sources in this project. No C wrapper/binding layer is added by this project.
- Uses `curl.c3l` (C3 vendor binding) for HTTP client and minimal `extern fn` declarations for OpenSSL crypto/TLS only.
- Default mode favors LocalSend interop (`https` on 53317). Set config to `http` for plain HTTP.

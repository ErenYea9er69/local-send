# LAN protocol v0.1

## Discovery beacon

The desktop periodically sends one UTF-8 JSON datagram to IPv4 multicast group `239.255.43.21`, UDP port `45873`.

```json
{
  "protocol": "lanbridge",
  "version": 1,
  "id": "random-desktop-instance-id",
  "name": "Windows Desktop",
  "platform": "windows",
  "address": "192.168.1.20",
  "port": 45874
}
```

Receivers should ignore packets with an unknown protocol or unsupported version. Device IDs are deduplication hints, not proof of identity.

## Pair request

`POST /api/v1/pair`

```json
{
  "code": "TEMPORARY-CODE",
  "device_id": "mobile-generated-id",
  "device_name": "Android phone",
  "platform": "android"
}
```

Successful response:

```json
{
  "token": "random-per-process-bearer-token",
  "expires_in_seconds": 86400
}
```

The current prototype keeps paired tokens in memory. The declared expiry is advisory in this starter; durable expiry and rotation still need implementation before production.

## File upload

`POST /api/v1/files`

Headers:

```http
Authorization: Bearer <token>
Content-Type: multipart/form-data
```

Each multipart part uses the field name `files`. The receiver sanitizes the supplied filename and avoids overwriting an existing file. It responds with the stored name, byte count, and SHA-256 digest for each completed file.

## Compatibility

Increment `version` for incompatible discovery changes. Keep the protocol description synchronized with both clients. Never use the IP address or beacon ID alone as authentication.

# Nginx Proxy Manager

1. **Hosts > Proxy Hosts > Add Proxy Host**
   - Domain Names: `push.example.com`
   - Scheme `http`, Forward Hostname/IP: the Docker host (or the container name `paperdeck-push` if NPM shares a
     Docker network with it), Forward Port `8080`
   - Enable *Block Common Exploits*. *Websockets Support* is not needed for the push server.
2. **SSL** tab: request a Let's Encrypt certificate, enable *Force SSL* and *HTTP/2*.
3. In `.env` set `PAPERDECK_PUBLIC_URL=https://push.example.com` and `PAPERDECK_TRUSTED_PROXIES=<NPM container IP or
   Docker subnet>`, then run `docker compose up -d` again.

For the bundled ntfy server create a second proxy host (`ntfy.example.com` -> port `2586`) and **enable
Websockets Support**. In its *Advanced* tab add

```
proxy_buffering off;
proxy_request_buffering off;
proxy_read_timeout 3600s;
```

so that long-lived subscriptions are not cut.

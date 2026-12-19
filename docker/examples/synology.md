# Synology DSM (Container Manager)

Requires DSM 7.2 or newer with *Container Manager* (x86_64 and ARM64 models; the image is multi-arch).

1. **File Station**: create the folder `docker/paperdeck` and put a copy of the root `docker-compose.yml` and a `.env`
   (from `.env.example`) there. Set `PAPERDECK_PUBLIC_URL` to your final HTTPS address.
2. **Container Manager > Project > Create**: name `paperdeck`, path `/volume1/docker/paperdeck`, *use existing
   docker-compose.yml*, finish. DSM pulls the image and starts the project.
3. **HTTPS**: *Control Panel > Login Portal > Advanced > Reverse Proxy > Create*
   - Source: HTTPS, hostname `push.example.com`, port 443
   - Destination: HTTP, `localhost`, port `8080`
   - For the bundled ntfy hostname (destination port `2586`) also open *Custom Header > Create > WebSocket*.
   Assign a Let's Encrypt certificate to the hostname in *Control Panel > Security > Certificate > Settings*.
4. Forward port 443 on your router only if Paperless-ngx or your phone must reach the server from outside your LAN;
   otherwise use a VPN such as Tailscale (see `tailscale.yml`).
5. Backups: run `scripts/backup.sh` from *Control Panel > Task Scheduler > Create > Scheduled Task > User-defined
   script* (as root), or include the project folder and the Docker volume in Hyper Backup.
6. Update: *Project > paperdeck > Action > Build* pulls the new image and recreates the container.

# Portainer stack

1. **Stacks > Add stack**, name `paperdeck`, build method *Web editor*.
2. Paste the content of the repository's root `docker-compose.yml` (push server only) or of
   `docker/compose-ntfy.yml` (push server + ntfy). For the second one, create `server.yml` on the host first (copy
   `docker/ntfy/server.yml`, set `base-url`) and change the bind mount `./ntfy/server.yml` to its absolute path, e.g.
   `/srv/paperdeck/ntfy/server.yml:/etc/ntfy/server.yml:ro`, because Portainer's web editor has no checkout next to
   the stack.
3. Portainer does not read a `.env` next to the stack. Add the values from `.env.example` under **Environment
   variables** below the editor (at least `PAPERDECK_PUBLIC_URL`). The `env_file:` entry is optional
   (`required: false`) and can stay.
4. **Deploy the stack**. If you did not set `PAPERDECK_ADMIN_PASSWORD`, open *Containers > paperdeck-push > Console*
   (`/bin/sh`) and run `cat /data/initial-admin-password.txt`, log in, change the password, then delete that file.
5. Update: *Stacks > paperdeck > Pull and redeploy*.
6. Backup: use `scripts/backup.sh` on the Docker host (see the self-hosting guide); the Portainer console cannot save
   files to the host.

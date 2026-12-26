# Nginx Proxy Manager: setup guide

Gives your apps an address like `https://flows.example.com` instead of `http://192.168.1.50:8032`. Replace `example.com`, `you` and `server` with your own values.

Already running your own Nginx Proxy Manager? [Keep it](../README.md#already-running-nginx-proxy-manager) and start at [step 3](#3-add-an-app).

## Before you start

- **Ports 80 and 443 must be free on the server.** This should print no program:
  ```bash
  sudo ss -ltnp '( sport = :80 or sport = :443 )'
  ```
- **On your router, forward only 80 and 443** to this server. Never forward 81, the admin page.
- **Add a DNS record** for each address, pointing to your public IP. On Cloudflare, you can leave it on *DNS only* until the certificate works.

## 1. Deploy it

```bash
sudo ./patfixit.sh deploy nginx-proxy-manager
sudo ./patfixit.sh status
```

If port 80 or 443 is taken, the deploy stops before changing anything and names what is using it.

## 2. Create the admin account right away

The first visitor becomes the admin. The admin page only listens on the server itself, so open a tunnel from your computer:

```bash
ssh -L 8181:127.0.0.1:81 you@server
```

Then open `http://127.0.0.1:8181` and create your account. There is no default password to change.

## 3. Add an app

In **Hosts → Proxy Hosts → Add Proxy Host**:

| Field | Value |
|---|---|
| Domain Names | `flows.example.com` |
| Scheme | `http` |
| Forward Hostname | the container name, `patfixit_<app>` |
| Forward Port | the **container** port, not the one in `status` |
| Websockets Support | on |

On the **SSL** tab, request a new certificate and turn on **Force SSL**.

Some common apps:

| App | Forward Hostname | Forward Port |
|---|---|---|
| Activepieces | `patfixit_activepieces` | `80` |
| Jellyfin | `patfixit_jellyfin` | `8096` |
| Guacamole | `patfixit_guacamole` | `8080` |

For any other app, `sudo docker port patfixit_<app>` shows the container port on the left.

Don't publish admin apps (Portainer, Dozzle, Termix, Guacamole…) without an **Access List**, or keep them on a VPN. Whoever gets into them can control your server or the machines behind it.

## 4. Activepieces: set its public address

Services such as GitHub and Slack send webhooks to the address in `AP_FRONTEND_URL`. PatFixIt sets it to `http://<server IP>:<port>`, which the internet can't reach on a home network, so those triggers never fire. Once `https://flows.example.com` opens from outside your network, set it in an override file, which redeploys never touch.

If `docker-compose.override.yml` already exists in that folder, add the setting to it instead of running this:

```bash
cd ~/patfixit/data/activepieces
sudo tee docker-compose.override.yml >/dev/null <<'YAML'
services:
  activepieces:
    environment:
      AP_FRONTEND_URL: "https://flows.example.com"
YAML
sudo docker compose config -q && sudo docker compose up -d
```

Activepieces restarts, so it is down for a moment. Check the result:

```bash
sudo docker exec patfixit_activepieces printenv AP_FRONTEND_URL
```

Webhooks are registered with the address in use when a flow is published. Turn flows that were already on off and on again.

To undo it, delete the override file and run `sudo docker compose up -d` in the same folder.

## Check it works

From a phone with Wi-Fi off, or any other network:

```bash
curl -I https://flows.example.com
```

On the server, this shows the certificate's issuer, names and expiry:

```bash
sudo ./patfixit.sh nettest tls flows.example.com
```

## Common problems

| Problem | Fix |
|---|---|
| 502 Bad Gateway | Use the container name and container port. `127.0.0.1` is the proxy itself |
| The certificate request fails | Port 80 must reach this server from the internet, and the DNS record must point to your public IP |
| Works outside but not at home | Your router may not support NAT loopback. Point the name at the server's LAN IP in your local DNS |

## Remove it

```bash
sudo ./patfixit.sh remove nginx-proxy-manager   # keeps hosts and certificates
```

Every site behind it is unreachable until you deploy it again.

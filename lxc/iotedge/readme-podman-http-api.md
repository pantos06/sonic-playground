Run it
chmod +x setup-podman-http-api.sh
sudo ./setup-podman-http-api.sh

Optional overrides
sudo PODMAN_API_PORT=2375 \
     LXC1_IP=10.0.3.100 \
     BIND_ADDR=10.0.3.100 \
     ./setup-podman-http-api.sh

Expected result

On lxc-1:

ss -lntp | grep 2375
# LISTEN 0 4096 10.0.3.100:2375 ...


On lxc-2:

curl http://10.0.3.100:2375/version

# OpenMRS Deployment Guide for Proxmox LXC (k3s Single Node)

This guide is for running OpenMRS on a Proxmox LXC container with k3s.

LXC is possible, but it needs extra kernel/cgroup permissions and enough memory. If these are not set correctly, pods may show `CrashLoopBackOff` or stay `0/1`.

## Minimum Requirements

Use these as a practical baseline:

- Proxmox VE 8.x host
- Ubuntu 22.04 LXC container
- 4 vCPU (minimum), 6 vCPU recommended
- 8 GB RAM (minimum), 12 GB recommended
- 40 GB disk (minimum), 60 GB recommended
- Privileged container recommended for easiest k3s setup
- Nesting enabled
- Keyctl enabled

## 1) Create and Configure the LXC on Proxmox Host

Use this command on Proxmox host (your provided spec):

```bash
# Example create command (replace CT ID/IP/password as needed)
pct create 161 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst \
  --hostname CT161 \
  --password 'Emr#2500' \
  --unprivileged 0 \
  --cores 4 \
  --memory 8192 \
  --swap 2048 \
  --rootfs local:100 \
  --net0 name=eth0,bridge=vmbr0,firewall=1,gw=192.168.68.1,ip=192.168.68.61/24,type=veth \
  --ostype ubuntu \
  --features nesting=1,keyctl=1 \
  --start 0

# Enable required LXC features
pct set 161 -features nesting=1,keyctl=1

# Give enough resources
pct set 161 -cores 4
pct set 161 -memory 8192
pct set 161 -swap 2048

# Optional but recommended for stability
pct set 161 -onboot 1
```

Append these lines to `/etc/pve/lxc/161.conf`:

```ini
lxc.apparmor.profile: unconfined
lxc.cgroup2.devices.allow: a
lxc.mount.auto: proc:rw sys:rw
```

Then restart the container:

```bash
pct restart 161
```

## 2) Prepare OS Inside the LXC

Enter container shell:

```bash
pct enter 161
```

Install base packages:

```bash
apt-get update
apt-get install -y curl wget gnupg2 ca-certificates apt-transport-https \
  software-properties-common conntrack iptables
```

Set required kernel params:

```bash
cat <<'EOF' >/etc/sysctl.d/99-kubernetes.conf
net.ipv4.ip_forward=1
net.bridge.bridge-nf-call-iptables=1
net.bridge.bridge-nf-call-ip6tables=1
EOF

sysctl --system
```

## 3) Install k3s

```bash
curl -sfL https://get.k3s.io | sh -
systemctl enable k3s
systemctl start k3s

# Verify
kubectl get nodes
kubectl get pods -A
```

If `kubectl` is not on PATH:

```bash
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
ln -sf /usr/local/bin/kubectl /usr/bin/kubectl
```

## 4) Install Helm

```bash
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version
```

## 5) Install ingress-nginx

This chart uses `nginx` as the ingress class (`global.defaultIngressClass=nginx`), so we must install `ingress-nginx`.

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/cloud/deploy.yaml
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s
```

For LXC access from the host network, expose it as `NodePort`:

```bash
kubectl patch svc ingress-nginx-controller -n ingress-nginx \
  -p '{"spec":{"type":"NodePort"}}'
kubectl get svc -n ingress-nginx ingress-nginx-controller
```

## 6) Deploy OpenMRS (Backend + DB)

Inside LXC:

```bash
git clone https://github.com/openmrs/openmrs-contrib-cluster.git
cd openmrs-contrib-cluster/helm/openmrs-backend

helm repo add bitnami https://charts.bitnami.com/bitnami
helm repo update
helm dependency update

kubectl create namespace openmrs || true

helm upgrade --install openmrs-backend . \
  --namespace openmrs \
  --set mariadb.enabled=true \
  --set mariadb.architecture=standalone \
  --set global.defaultStorageClass=local-path \
  --set global.defaultIngressClass=nginx \
  --set ingress.enabled=true \
  --set replicaCount=1
```

## 7) Deploy Frontend

```bash
cd ../openmrs-frontend
helm upgrade --install openmrs-frontend . \
  --namespace openmrs \
  --set global.defaultIngressClass=nginx \
  --set ingress.enabled=true
```

## 8) Access from Browser

Then access:

- `http://<LXC_IP>/openmrs/spa/home`
- `http://<LXC_IP>/openmrs/`

## Troubleshooting (Most Important)

### CrashLoopBackOff on openmrs-backend

Run:

```bash
kubectl describe pod -n openmrs -l app.kubernetes.io/name=openmrs-backend
kubectl logs -n openmrs -l app.kubernetes.io/name=openmrs-backend --previous
```

Check for:

- `Startup probe failed`
- `Liveness probe failed`
- `OOMKilled`

If OOM occurs, increase backend memory limits in `helm/openmrs-backend/values.yaml`.

### Pod stuck at 0/1 Ready

Usually readiness probe is failing while app is still starting. Wait longer and review:

```bash
kubectl get pods -n openmrs -w
kubectl logs -n openmrs -l app.kubernetes.io/name=openmrs-backend -f
```

### DB connectivity issue

```bash
kubectl get svc -n openmrs
kubectl exec -it -n openmrs $(kubectl get pod -n openmrs -l app.kubernetes.io/name=openmrs-backend -o jsonpath='{.items[0].metadata.name}') -- printenv | grep OMRS_DB
```

## Recommended LXC Notes

- Prefer privileged LXC for k3s unless you are experienced with unprivileged tuning.
- Avoid very small memory sizes (4 GB often causes instability with backend + db).
- Keep swap enabled.
- Use fast disk storage if possible (startup and DB speed matter for probes).

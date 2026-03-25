# OpenMRS k3s Commands (Corrected)

Use these commands in order on your Linux VM/LXC where k3s is installed.

## 0) Create LXC on Proxmox host (optional, if not created yet)

```bash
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
```

## 1) Install k3s and verify

```bash
curl -sfL https://get.k3s.io | sh -
sudo k3s kubectl get nodes
```

## 2) Configure kubectl

```bash
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$USER":"$USER" ~/.kube/config
kubectl get nodes
```

## 3) Install Helm

```bash
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version
```

## 4) Install ingress-nginx

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/cloud/deploy.yaml
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s
```

For VM/LXC IP access:

```bash
kubectl patch svc ingress-nginx-controller -n ingress-nginx \
  -p '{"spec":{"type":"NodePort","ports":[{"port":80,"targetPort":80,"protocol":"TCP","name":"http"},{"port":443,"targetPort":443,"protocol":"TCP","name":"https"}]}}'
kubectl get svc -n ingress-nginx ingress-nginx-controller
```

## 5) Clone repo and prepare chart

```bash
git clone https://github.com/openmrs/openmrs-contrib-cluster.git
cd openmrs-contrib-cluster/helm/openmrs-backend
helm repo add bitnami https://charts.bitnami.com/bitnami
helm repo update
helm dependency update
kubectl create namespace openmrs || true
```

## 6) Deploy backend + MariaDB

```bash
helm upgrade --install openmrs-backend . \
  --namespace openmrs \
  --set mariadb.enabled=true \
  --set mariadb.architecture=standalone \
  --set mariadb.primary.persistence.storageClass=local-path \
  --set mariadb.auth.rootPassword=Root123 \
  --set mariadb.auth.database=openmrs \
  --set mariadb.auth.username=openmrs \
  --set mariadb.auth.password=OpenMRS123 \
  --set global.defaultStorageClass=local-path \
  --set global.defaultIngressClass=nginx \
  --set replicaCount=1 \
  --set persistence.enabled=true \
  --set persistence.size=8Gi \
  --set ingress.enabled=true
```

Watch startup:

```bash
kubectl get pods -n openmrs -w
kubectl logs -n openmrs -l app.kubernetes.io/name=openmrs-backend --tail=100
```

## 7) Deploy frontend

```bash
cd ../openmrs-frontend
helm upgrade --install openmrs-frontend . \
  --namespace openmrs \
  --set global.defaultIngressClass=nginx \
  --set replicaCount=1 \
  --set ingress.enabled=true
kubectl get pods -n openmrs
```

## 8) Access URLs

```text
http://<SERVER_IP>/openmrs/spa/home
http://<SERVER_IP>/openmrs/
```

## 9) CrashLoopBackOff checks

```bash
kubectl get pods -n openmrs
kubectl describe pod -n openmrs -l app.kubernetes.io/name=openmrs-backend
kubectl logs -n openmrs -l app.kubernetes.io/name=openmrs-backend --previous
kubectl logs -n openmrs -l app.kubernetes.io/name=openmrs-backend --tail=200
```

Look for:

- `Startup probe failed`
- `Liveness probe failed`
- `OOMKilled`

## 10) Useful reset commands

```bash
helm uninstall openmrs-frontend -n openmrs || true
helm uninstall openmrs-backend -n openmrs || true
kubectl delete pvc --all -n openmrs || true
kubectl delete namespace openmrs || true
kubectl create namespace openmrs
```

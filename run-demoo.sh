#!/bin/bash
# Network Policy Lab - one-command automation
# Usage:
#   ./run-demo.sh full      build everything from scratch, then run the demo
#   ./run-demo.sh demo      cluster already exists: run only the before/after demo
#   ./run-demo.sh cleanup   delete the cluster
# Set DEMO_PAUSE=0 to run without waiting for Enter between stages.

CLUSTER=netpol-lab
NS=netpol-lab
CTX=kind-$CLUSTER
PAUSE=${DEMO_PAUSE:-1}
cd "$(dirname "$0")" || exit 1
mkdir -p evidence

banner() { echo; echo "##############################################"; echo "# $1"; echo "##############################################"; }
pause()  { [ "$PAUSE" = "1" ] && read -r -p ">> Press Enter to continue..." _; }
die()    { echo "ERROR: $1"; exit 1; }

ensure_test_script() {
  [ -f test-matrix.sh ] && return
  cat > test-matrix.sh << 'TESTEOF'
#!/bin/bash
NS=netpol-lab
test_path() {
  src=$1; dst=$2; expected=$3
  res=$(kubectl exec -n $NS deploy/$src -- python -c "import requests; print(requests.get('http://localhost:8080/call?target=http://$dst:8080/').json()['result'])" 2>/dev/null)
  if [ "$res" = "ALLOWED" ]; then actual="ALLOW"; else actual="DENY"; fi
  if [ "$actual" = "$expected" ]; then verdict="PASS"; else verdict="FAIL"; fi
  printf "%-12s -> %-10s  expected: %-6s actual: %-6s %s\n" "$src" "$dst" "$expected" "$actual" "$verdict"
}
echo "=============================================="
echo " Network Policy Test Matrix  -  $(date)"
echo "=============================================="
echo "--- Required paths (from project brief) ---"
test_path frontend backend  ALLOW
test_path backend  database ALLOW
test_path frontend database DENY
echo "--- Reverse paths (should all be denied) ---"
test_path backend  frontend DENY
test_path database backend  DENY
test_path database frontend DENY
echo "=============================================="
TESTEOF
  chmod +x test-matrix.sh
}

check_prereqs() {
  banner "Checking tools"
  for t in docker kind kubectl ansible-playbook; do
    command -v $t >/dev/null || die "$t is not installed"
    echo "OK: $t"
  done
  docker ps >/dev/null 2>&1 || die "Docker is not running or you lack permission (try: newgrp docker)"
  ansible-galaxy collection list 2>/dev/null | grep -q kubernetes.core || die "Run: ansible-galaxy collection install kubernetes.core"
}

create_cluster() {
  banner "Creating kind cluster + Calico"
  if kind get clusters 2>/dev/null | grep -qx $CLUSTER; then
    echo "Cluster $CLUSTER already exists, skipping creation."
  else
    [ -f kind-config.yaml ] || cat > kind-config.yaml << 'KINDEOF'
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
networking:
  disableDefaultCNI: true
  podSubnet: 192.168.0.0/16
nodes:
  - role: control-plane
  - role: worker
KINDEOF
    kind create cluster --name $CLUSTER --config kind-config.yaml || die "cluster creation failed"
    kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/calico.yaml || die "Calico install failed"
  fi
  echo "Waiting for Calico (can take several minutes)..."
  kubectl -n kube-system rollout status ds/calico-node --timeout=900s || die "calico-node not ready"
  kubectl -n kube-system rollout status deploy/calico-kube-controllers --timeout=600s || die "calico controllers not ready"
  kubectl wait --for=condition=Ready nodes --all --timeout=600s || die "nodes not ready"
  kubectl get nodes
}

build_images() {
  banner "Building Docker images and loading into kind"
  for s in frontend backend database; do
    docker build --provenance=false -t netpol-$s:v1 $s/ || die "build of $s failed"
  done
  kind load docker-image netpol-frontend:v1 netpol-backend:v1 netpol-database:v1 --name $CLUSTER || die "image load failed"
}

deploy_apps() {
  banner "Deploying the three microservices"
  kubectl apply -f k8s/apps.yaml || die "apply failed"
  for s in frontend backend database; do
    kubectl -n $NS rollout status deploy/$s --timeout=300s || die "$s did not become ready"
  done
  kubectl get pods -n $NS --show-labels
}

run_demo() {
  ensure_test_script

  banner "STAGE 1/4: BEFORE - no policies (everything open)"
  kubectl delete networkpolicy --all -n $NS >/dev/null 2>&1
  sleep 10
  echo "Note: DENY rows will show FAIL here. That is the insecure default."
  ./test-matrix.sh | tee evidence/1-before-policies.txt
  pause

  banner "STAGE 2/4: Default-deny applied (everything blocked)"
  kubectl apply -f k8s/00-default-deny.yaml
  sleep 10
  echo "Note: ALLOW rows will show FAIL here. Nothing is permitted yet."
  ./test-matrix.sh | tee evidence/2-default-deny.txt
  pause

  banner "STAGE 3/4: Ansible deploys all policies"
  ansible-playbook -i ansible/inventory.ini ansible/deploy-policies.yml | tee evidence/3-ansible-deployed.txt
  pause

  banner "STAGE 4/4: FINAL RESULT - zero-trust segmentation"
  ./test-matrix.sh | tee evidence/4-after-policies.txt
  kubectl get networkpolicy -n $NS | tee evidence/policies.txt
  kubectl get pods -n $NS --show-labels > evidence/pods.txt
  kubectl describe networkpolicy -n $NS > evidence/policies-detail.txt

  banner "DONE - evidence saved in ./evidence"
  ls evidence
  if grep -c PASS evidence/4-after-policies.txt | grep -qx 6; then
    echo "RESULT: all 6 paths PASS"
  else
    echo "RESULT: some paths FAILED, check evidence/4-after-policies.txt"
  fi
}

case "$1" in
  full)    check_prereqs; ensure_test_script; create_cluster; build_images; deploy_apps; run_demo ;;
  demo)    check_prereqs; kubectl config use-context $CTX >/dev/null; run_demo ;;
  cleanup) kind delete cluster --name $CLUSTER ;;
  *)       echo "Usage: $0 {full|demo|cleanup}"; exit 1 ;;
esac

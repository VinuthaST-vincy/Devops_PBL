# Project 36: Kubernetes Network Policy Laboratory

Zero-trust-style communication restrictions between microservices, using Docker, Kubernetes NetworkPolicies (enforced by Calico) and Ansible.

## 1. Problem

By default, every pod in a Kubernetes cluster can talk to every other pod. If the frontend is compromised, an attacker can reach the database directly.

## 2. Solution

Apply a **default-deny** policy, then allow only the connections that are required (least privilege).

| Path | Required result |
|---|---|
| Frontend -> Backend | ALLOW |
| Backend -> Database | ALLOW |
| Frontend -> Database | DENY |

## 3. Architecture

```
Before:  Frontend <-> Backend <-> Database   (everything open)

After:   Frontend --> Backend --> Database
              X------------------>           (direct access blocked)
```

## 4. Tools

| Tool | Role |
|---|---|
| Docker | Builds the three microservice images (Python Flask) |
| kind | Local Kubernetes cluster (1 control-plane, 1 worker) |
| Calico | CNI plugin that enforces NetworkPolicies |
| Kubernetes | Deployments, Services, NetworkPolicies |
| Ansible | Automates deployment of the policies |

## 5. Project structure

```
netpol-lab/
├── frontend/  backend/  database/   (app.py, Dockerfile, requirements.txt)
├── k8s/
│   ├── apps.yaml                        namespace, deployments, services
│   ├── 00-default-deny.yaml             deny all ingress
│   ├── 01-allow-frontend-to-backend.yaml
│   └── 02-allow-backend-to-database.yaml
├── ansible/
│   ├── inventory.ini
│   └── deploy-policies.yml
├── test-matrix.sh                       tests all 6 paths
├── run-demoo.sh                          one-command automation
├── kind-config.yaml
└── evidence/                            saved test output
```

## 6. How it works

- Each service has `/` (replies with its name) and `/call?target=URL` (tries to reach another service and reports ALLOWED or BLOCKED).
- Pods are labeled `app=frontend`, `app=backend`, `app=database`.
- `default-deny-ingress` selects every pod and allows no incoming traffic.
- `allow-frontend-to-backend` lets only `app=frontend` pods reach `app=backend` on TCP 8080.
- `allow-backend-to-database` lets only `app=backend` pods reach `app=database` on TCP 8080.
- No rule exists for Frontend -> Database, so it stays denied.
- The Ansible playbook applies the three policies and runs the test matrix. Setting `policy_state=absent` removes them.

## 7. How to run

```bash
./run-demo.sh full      # build everything from scratch, then run the demo
./run-demo.sh demo      # cluster exists: run the before/after demo
./run-demo.sh cleanup   # delete the cluster
DEMO_PAUSE=0 ./run-demo.sh demo   # no pauses
```

Manual Ansible run:

```bash
ansible-playbook -i ansible/inventory.ini ansible/deploy-policies.yml
ansible-playbook -i ansible/inventory.ini ansible/deploy-policies.yml -e policy_state=absent
```

## 8. Results

| Stage | Frontend->Backend | Backend->Database | Frontend->Database |
|---|---|---|---|
| 1. No policies | ALLOW | ALLOW | ALLOW (insecure) |
| 2. Default-deny | DENY | DENY | DENY |
| 3. Allow rules applied | ALLOW | ALLOW | DENY |

Reverse paths (Backend->Frontend, Database->Backend, Database->Frontend) are denied in the final state, so the rules are one-directional.

Raw output for every stage is in `evidence/`.

## 9. Challenges and fixes

- **Policies silently ignored:** kind's default network plugin does not enforce NetworkPolicies, so the default CNI was disabled and Calico installed.
- **Image pull timeouts:** DNS inside the cluster nodes timed out. Fixed by setting DNS servers in Docker's `daemon.json`.
- **Image load errors:** newer Docker builds multi-platform manifests. Built with `--provenance=false`.

## 10. Limitations and future work

- Only **ingress** is restricted. Egress policies would add a second layer.
- Policies are namespace-scoped. A multi-namespace design would use `namespaceSelector`.
- NetworkPolicies work at layers 3 and 4. Layer 7 control would need a service mesh.
- Policies could be validated in a CI pipeline before deployment.

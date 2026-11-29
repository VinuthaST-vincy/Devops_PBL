#!/bin/bash
# Tests every service-to-service path and prints ALLOW / DENY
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

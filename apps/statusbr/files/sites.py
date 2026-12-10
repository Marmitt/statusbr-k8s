# The cluster's site list. It replaces StatusBR's sites.py inside the pods
# (mounted from a ConfigMap), so the cluster's checker only checks the test
# sites running in the cluster and never adds load to the real government
# sites. Keep the same shape as the original: SITES and NAMES.
SITES = [
    {"name": "Test site A (in the cluster)", "url": "http://test-site-a:8080/"},
    {"name": "Test site B (in the cluster)", "url": "http://test-site-b:8080/"},
]

NAMES = {s["url"]: s["name"] for s in SITES}

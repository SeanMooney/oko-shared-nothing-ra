# Troubleshooting Guide

This document covers common issues encountered when deploying the shared-nothing OpenStack reference architecture.

## Table of Contents

- [MetalLB and External Traffic](#metallb-and-external-traffic)
- [Dataplane NodeSet Issues](#dataplane-nodeset-issues)
- [DNS Resolution](#dns-resolution)
- [Network Configuration](#network-configuration)

---

## MetalLB and External Traffic

### Issue: LoadBalancer services unreachable from external hosts

**Symptoms:**
- ARP works (can ping the MetalLB IP at L2)
- Services accessible from within CRC/OpenShift
- Services timeout when accessed from EDPM VMs or the hypervisor host
- `dig @<metallb-ip>` times out from external hosts

**Example:**
```bash
# From EDPM VM - ARP works
[cloud-admin@edpm-compute-1 ~]$ arping -I br-ex 192.168.122.80
ARPING 192.168.122.80 from 192.168.122.101 br-ex
Unicast reply from 192.168.122.80 [52:54:00:11:11:10]  1.176ms

# But DNS query times out
[cloud-admin@edpm-compute-1 ~]$ dig @192.168.122.80 edpm-compute-1.ctlplane.example.com
;; connection timed out; no servers could be reached
```

**Root Cause:**
OVN-Kubernetes by default does not route external traffic through the host network stack. MetalLB announces the IP via ARP, but incoming packets are not properly forwarded to the pods.

**Solution:**
Enable routing via host and global IP forwarding in OVN-Kubernetes:

```bash
oc patch network.operator cluster -p '{"spec":{"defaultNetwork":{"ovnKubernetesConfig":{"gatewayConfig":{"routingViaHost": true, "ipForwarding": "Global"}}}}}' --type=merge
```

**Explanation:**
- `routingViaHost: true` - Routes external traffic through the host network stack instead of OVN's internal routing
- `ipForwarding: Global` - Enables IP forwarding for all interfaces, not just OVN-managed ones

**Verification:**
```bash
# Check the configuration was applied
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig}'

# Wait for the network operator to reconcile
oc get co network

# Test from EDPM VM
dig @192.168.122.80 edpm-compute-1.ctlplane.example.com
```

**Note:** This change will cause a brief network disruption as OVN reconfigures. The change is required for MetalLB L2 mode to work correctly with external clients.

---

## Dataplane NodeSet Issues

### Issue: NodeSetIPReservationReady not ready - no NetConfig CR exists

**Symptoms:**
```yaml
- message: NodeSetIPReservationReady error occurred no NetConfig CR exists yet
  reason: Error
  status: "False"
  type: Ready
```

**Root Cause:**
The `NetConfig` CR that defines network subnets for IPAM is missing.

**Solution:**
Ensure a `NetConfig` CR is created before deploying the dataplane. Example:

```yaml
apiVersion: network.openstack.org/v1beta1
kind: NetConfig
metadata:
  name: netconfig
spec:
  networks:
  - name: ctlplane
    dnsDomain: ctlplane.example.com
    subnets:
    - name: subnet1
      allocationRanges:
      - end: 192.168.122.120
        start: 192.168.122.100
      cidr: 192.168.122.0/24
      gateway: 192.168.122.1
  - name: internalapi
    dnsDomain: internalapi.example.com
    subnets:
    - name: subnet1
      allocationRanges:
      - end: 172.17.0.250
        start: 172.17.0.100
      cidr: 172.17.0.0/24
      vlan: 20
  # ... additional networks
```

### Issue: NodeSetDNSDataReady not ready

**Symptoms:**
```yaml
- message: NodeSetDNSDataReady not yet ready
  reason: Requested
  status: "False"
  type: NodeSetDNSDataReady
```

**Root Cause:**
The DNS service (DNSMasq) is not enabled in the OpenStackControlPlane.

**Solution:**
Enable DNS in the OpenStackControlPlane configuration:

```yaml
apiVersion: core.openstack.org/v1beta1
kind: OpenStackControlPlane
metadata:
  name: openstack
spec:
  dns:
    enabled: true
    template:
      dnsDataLabelSelectorValue: dnsdata
      options:
      - key: server
        values:
        - 192.168.122.1
      override:
        service:
          metadata:
            annotations:
              metallb.universe.tf/address-pool: ctlplane
              metallb.universe.tf/allow-shared-ip: ctlplane
              metallb.universe.tf/loadBalancerIPs: 192.168.122.80
          spec:
            type: LoadBalancer
      replicas: 1
```

---

## DNS Resolution

### Diagnosing DNS Issues

**Check DNSMasq service status:**
```bash
oc get svc,pods -n openstack | grep -i dns
oc get dnsmasq -n openstack
```

**Check DNSData resources:**
```bash
oc get dnsdata -n openstack
```

**Test DNS from within OpenShift:**
```bash
# Get the DNS pod
DNS_POD=$(oc get pod -n openstack -l service=dnsmasq -o name | head -1)

# Check if it's listening
oc exec -n openstack $DNS_POD -- ss -tulpn | grep 53

# Check logs
oc logs -n openstack $DNS_POD
```

**Test DNS externally:**
```bash
# From EDPM VM or host
dig @192.168.122.80 edpm-compute-0.ctlplane.example.com

# Use TCP if UDP fails
dig @192.168.122.80 +tcp edpm-compute-0.ctlplane.example.com
```

---

## Network Configuration

### Verifying MetalLB Configuration

**Check IPAddressPools:**
```bash
oc get ipaddresspool -n metallb-system
```

**Check L2Advertisements:**
```bash
oc get l2advertisement -n metallb-system -o yaml
```

**Check MetalLB speaker logs:**
```bash
oc logs -n metallb-system -l component=speaker --tail=50
```

### Verifying Network Connectivity

**From EDPM VM:**
```bash
# Check ARP
arping -I br-ex 192.168.122.80

# Check routing
ip route get 192.168.122.80

# Check connectivity to CRC node
ping 192.168.122.10
```

**From CRC node:**
```bash
# Check interface configuration
ip addr show ospbr

# Check routing
ip route

# Capture traffic (useful for debugging)
sudo tcpdump -i ospbr port 53 -n
```

### Verifying OVN Configuration

**Check OVN gateway config:**
```bash
oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig}' | jq .
```

**Check network operator status:**
```bash
oc get co network
oc describe co network
```

---

## Quick Reference

| Issue | Quick Fix |
|-------|-----------|
| MetalLB unreachable externally | `oc patch network.operator cluster -p '{"spec":{"defaultNetwork":{"ovnKubernetesConfig":{"gatewayConfig":{"routingViaHost": true, "ipForwarding": "Global"}}}}}' --type=merge` |
| No NetConfig CR | Create NetConfig with network subnets |
| DNS not ready | Enable `dns` in OpenStackControlPlane |
| NodeSet stuck | Check `oc describe openstackdataplanenodeset <name>` for conditions |


# Red Hat OpenStack Services on OpenShift 18.0

## Deploying a Shared-Nothing Architecture

Deploying a shared-nothing architecture for Red Hat OpenStack Services on OpenShift (RHOSO) to eliminate performance bottlenecks and single points of failure at scale.

---

# Table of Contents

- [Providing Feedback on Red Hat Documentation](#providing-feedback-on-red-hat-documentation)
- [Chapter 1. Overview of Shared-Nothing Architecture](#chapter-1-overview-of-shared-nothing-architecture)
  - [1.1. What is Shared-Nothing Architecture?](#11-what-is-shared-nothing-architecture)
  - [1.2. Benefits of Shared-Nothing Deployment](#12-benefits-of-shared-nothing-deployment)
  - [1.3. ANSSI SecNumCloud Compliance](#13-anssi-secnumcloud-compliance)
  - [1.4. Lessons from CERN at Scale](#14-lessons-from-cern-at-scale)
- [Chapter 2. Configuring the Control Plane](#chapter-2-configuring-the-control-plane)
  - [2.1. Prerequisites](#21-prerequisites)
  - [2.2. Service-to-Infrastructure Mapping](#22-service-to-infrastructure-mapping)
  - [2.3. Network Configuration Requirements](#23-network-configuration-requirements)
  - [2.4. Deploying the OpenStackControlPlane CR](#24-deploying-the-openstackcontrolplane-cr)
  - [2.5. Validating the Control Plane Deployment](#25-validating-the-control-plane-deployment)
- [Chapter 3. Configuring the Data Plane](#chapter-3-configuring-the-data-plane)
  - [3.1. Prerequisites](#31-prerequisites)
  - [3.2. Data Plane Node Services List](#32-data-plane-node-services-list)
  - [3.3. Deploying the OpenStackDataPlaneNodeSet CR](#33-deploying-the-openstackdataplanenodeset-cr)
  - [3.4. Deploying the OpenStackDataPlaneDeployment CR](#34-deploying-the-openstackdataplanedeployment-cr)
  - [3.5. Validating the Data Plane Deployment](#35-validating-the-data-plane-deployment)
- [Chapter 4. Validating the Deployment](#chapter-4-validating-the-deployment)
  - [4.1. Running Infrastructure Tests](#41-running-infrastructure-tests)
  - [4.2. Running Integration Tests with Tempest](#42-running-integration-tests-with-tempest)
- [Appendix A. Example Manifests](#appendix-a-example-manifests)
- [Appendix B. References](#appendix-b-references)

---

# Providing Feedback on Red Hat Documentation

We appreciate your input on our documentation. Tell us how we can make it better.

Use the Create Issue form to provide feedback on the documentation for Red Hat OpenStack Services on OpenShift (RHOSO). When you create an issue for RHOSO documents, the issue is recorded in the RHOSO Jira project, where you can track the progress of your feedback.

---

# Chapter 1. Overview of Shared-Nothing Architecture

This chapter describes the shared-nothing architecture pattern for deploying Red Hat OpenStack Services on OpenShift at scale.

## 1.1. What is Shared-Nothing Architecture?

Traditional OpenStack deployments share infrastructure components across all services:

- **One MariaDB cluster** serving Keystone, Nova, Neutron, Glance, Cinder, and other services
- **Shared RabbitMQ** for all inter-service messaging
- **Centralized Memcached** for token caching and sessions

This approach creates performance bottlenecks at scale. When Nova experiences database query contention during mass instance creation, all other services suffer latency degradation. A single RabbitMQ cluster becomes a throughput bottleneck, with operators reporting consistent CPU saturation at 2,000+ hypervisors.

The shared-nothing pattern inverts this design: **each OpenStack service gets its own dedicated infrastructure**.

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         CONTROL PLANE (OpenShift)                           │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐  ┌─────────────┐        │
│  │  Keystone   │  │   Glance    │  │    Nova     │  │  Neutron    │  ...   │
│  │  ─────────  │  │  ─────────  │  │  ─────────  │  │  ─────────  │        │
│  │ db-keystone │  │  db-glance  │  │db-nova-cell0│  │ db-neutron  │        │
│  │ rabbit-ks   │  │             │  │db-nova-cell1│  │rabbit-neutron        │
│  │memcached-ks │  │memcached-gl │  │rabbit-cell0 │  │memcached-n  │        │
│  └─────────────┘  └─────────────┘  │rabbit-cell1 │  └─────────────┘        │
│                                    │memcached-nova                         │
│                                    └─────────────┘                          │
├─────────────────────────────────────────────────────────────────────────────┤
│                           DATA PLANE (RHEL Nodes)                           │
├─────────────────────────────────────────────────────────────────────────────┤
│  ┌──────────────────┐  ┌──────────────────┐                                │
│  │  edpm-compute-0  │  │  edpm-compute-1  │  ...                           │
│  │  ──────────────  │  │  ──────────────  │                                │
│  │  libvirt + nova  │  │  libvirt + nova  │                                │
│  │  ovn-controller  │  │  ovn-controller  │                                │
│  └──────────────────┘  └──────────────────┘                                │
└─────────────────────────────────────────────────────────────────────────────┘
```

## 1.2. Benefits of Shared-Nothing Deployment

| Benefit | Description |
|---------|-------------|
| **Performance Isolation** | Nova's database spikes don't affect Glance. Neutron's messaging load doesn't contend with Cinder's volume operations. |
| **Horizontal Scalability** | When a service reaches limits, scale that service independently. No shared infrastructure upgrades required. |
| **Fault Isolation** | Database failures in Nova don't cascade to authentication. RabbitMQ failures are service-specific. |
| **Smaller Failure Domains** | Issues affect only one service or cell, not the entire cloud. |
| **Operational Simplicity** | Scale individual components without touching others. No complex cluster recovery procedures. |

## 1.3. ANSSI SecNumCloud Compliance

This architecture aligns with **ANSSI SecNumCloud requirements** for cloud infrastructure security.

### R32: Database Isolation

> "Ne pas mutualiser les services de bases de données" (Do not share database services)

Each OpenStack service has its own Galera cluster, preventing cross-service data access and limiting blast radius of database compromises.

### R33: Cache Isolation

> "Ne pas mutualiser les services de caches" (Do not share caching services)

Per-service Memcached instances prevent cache poisoning attacks from affecting multiple services.

### R34/R47: Messaging Isolation

Dedicated RabbitMQ instances per service with proper network segmentation and ACLs.

### 13.2a: Network Segmentation

The architecture implements multiple isolated networks:

- **ctlplane**: Control plane administration
- **internalapi**: Inter-service communication
- **storage**: Block and object storage traffic
- **tenant**: Customer network traffic

## 1.4. Lessons from CERN at Scale

CERN's experience scaling OpenStack from 2 cells to 75 cells with 8,000+ compute nodes provides concrete evidence for the shared-nothing approach. Their initial architecture used high-availability clusters for RabbitMQ and databases, but this created significant operational challenges.

**RabbitMQ Cluster Problems:**

- Constant issues with mirrored queues under high compute node load
- Network partitions left clusters unusable, requiring manual recovery
- Increasing cluster size to handle more nodes increased exposure to network partitions
- Fine-tuning configuration was "a continuous try and error approach in production"

**Database Cluster Problems:**

- High-availability database solutions were "not immune to network issues"
- Recovery from network partitions was "very challenging"
- Distributed control planes required expensive physical servers

**CERN's Solution:**

After learning from these failures, CERN made fundamental architectural changes that remain the foundation of their infrastructure today:

> "No database clusters; No RabbitMQ clusters."

Instead of clustering, they run **standalone database and RabbitMQ instances per cell**, accepting that individual instance failure is preferable to cluster-wide failures that cascade across the infrastructure. Today, their 75 cells are supported by 115 independent MySQL instances.

---

# Chapter 2. Configuring the Control Plane

This chapter describes how to configure and deploy the OpenStack control plane with a shared-nothing architecture.

## 2.1. Prerequisites

Before deploying the control plane, ensure you have:

- OpenShift 4.16+ cluster
- Required operators installed:
  - OpenStack Operator
  - NMState Operator
  - MetalLB Operator
  - Cert-manager Operator
- Network configuration completed (NetConfig, NetworkAttachmentDefinitions)
- Storage class available for persistent volumes

> **NOTE**
>
> This reference architecture uses `crc-csi-hostpath-provisioner` as the storage class. Adjust for your environment as needed.

## 2.2. Service-to-Infrastructure Mapping

This reference architecture demonstrates the following shared-nothing configuration:

### Databases (Galera)

| Service | Database Instance | Purpose |
|---------|-------------------|---------|
| Keystone | `db-keystone` | Identity and authentication data |
| Glance | `db-glance` | Image metadata |
| Nova (API) | `db-nova-cell0` | API database, cell mappings |
| Nova (Cell1) | `db-nova-cell1` | Instance data for cell1 |
| Neutron | `db-neutron` | Network configuration |
| Cinder | `db-cinder` | Volume metadata |
| Placement | `db-placement` | Resource provider inventory |

### Message Queues (RabbitMQ)

| Service | RabbitMQ Instance | Purpose |
|---------|-------------------|---------|
| Keystone | `rabbit-keystone` | Event notifications |
| Nova (Cell0) | `rabbit-nova-cell0` | API-level messaging |
| Nova (Cell1) | `rabbit-nova-cell1` | Compute messaging for cell1 |
| Neutron | `rabbit-neutron` | Network agent communication |
| Cinder | `rabbit-cinder` | Volume operations messaging |
| Swift | `rabbit-swift` | Object storage messaging |

### Caching (Memcached)

| Service | Memcached Instance | Purpose |
|---------|-------------------|---------|
| Keystone | `memcached-keystone` | Token caching |
| Nova | `memcached-nova` | Instance/flavor caching |
| Glance | `memcached-glance` | Image metadata caching |
| Neutron | `memcached-neutron` | Network configuration caching |
| Cinder | `memcached-cinder` | Volume metadata caching |
| Swift | `memcached-swift` | Object storage caching |

## 2.3. Network Configuration Requirements

The shared-nothing architecture requires proper network segmentation. Configure the following networks:

| Network | Purpose | Example CIDR |
|---------|---------|--------------|
| ctlplane | Control plane administration | 192.168.122.0/24 |
| internalapi | Inter-service communication | 172.17.0.0/24 |
| storage | Block and object storage traffic | 172.18.0.0/24 |
| storagemgmt | Storage management | 172.20.0.0/24 |
| tenant | Customer network traffic | 172.19.0.0/24 |

### Procedure

1. Create the NetConfig CR to define the network topology:

```yaml
apiVersion: network.openstack.org/v1beta1
kind: NetConfig
metadata:
  name: netconfig
  namespace: shared-nothing-ra-default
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
  # ... additional networks
```

2. Create NetworkAttachmentDefinition CRs for each network:

```yaml
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata:
  name: internalapi
  namespace: shared-nothing-ra-default
spec:
  config: |
    {
      "cniVersion": "0.3.1",
      "name": "internalapi",
      "type": "macvlan",
      "master": "internalapi",
      "ipam": {
        "type": "whereabouts",
        "range": "172.17.0.0/24"
      }
    }
```

## 2.4. Deploying the OpenStackControlPlane CR

The OpenStackControlPlane CR defines the complete control plane configuration with dedicated infrastructure per service.

### Procedure

1. Create a secret containing the service passwords:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: osp-secret
  namespace: shared-nothing-ra-default
type: Opaque
stringData:
  AdminPassword: <password>
  DbRootPassword: <password>
  KeystoneDatabasePassword: <password>
  # ... additional passwords
```

2. Create the OpenStackControlPlane CR with shared-nothing infrastructure configuration.

> **NOTE**
>
> See [examples/controlplane.yaml](../examples/controlplane.yaml) for a complete example manifest.

Key configuration sections for shared-nothing architecture:

**Galera Database Instances:**

```yaml
spec:
  galera:
    enabled: true
    templates:
      db-keystone:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-glance:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-nova-cell0:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-nova-cell1:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-neutron:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-cinder:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
      db-placement:
        replicas: 1
        secret: osp-secret
        storageRequest: 500M
```

**RabbitMQ Instances:**

```yaml
spec:
  rabbitmq:
    templates:
      rabbit-keystone:
        replicas: 1
      rabbit-nova-cell0:
        replicas: 1
      rabbit-nova-cell1:
        replicas: 1
      rabbit-neutron:
        replicas: 1
      rabbit-cinder:
        replicas: 1
      rabbit-swift:
        replicas: 1
```

**Memcached Instances:**

```yaml
spec:
  memcached:
    templates:
      memcached-keystone:
        replicas: 1
      memcached-nova:
        replicas: 1
      memcached-glance:
        replicas: 1
      memcached-neutron:
        replicas: 1
      memcached-cinder:
        replicas: 1
      memcached-swift:
        replicas: 1
```

**Service Configuration (Keystone Example):**

```yaml
spec:
  keystone:
    enabled: true
    template:
      databaseInstance: db-keystone
      memcachedInstance: memcached-keystone
      rabbitMqClusterName: rabbit-keystone
      secret: osp-secret
```

3. Apply the control plane configuration:

```bash
oc apply -k kuttl/test-suites/default/controlplane/
```

Or use the provided make target:

```bash
make kuttl-controlplane-deploy
```

4. Wait for the control plane to reach Ready status:

```bash
oc wait -n shared-nothing-ra-default openstackcontrolplane openstack \
  --for condition=Ready --timeout=300s
```

## 2.5. Validating the Control Plane Deployment

### Procedure

1. Verify the OpenStackControlPlane is Ready:

```bash
oc get openstackcontrolplane openstack -n shared-nothing-ra-default \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
```

2. Verify all Galera database instances are Ready:

```bash
for db in db-keystone db-glance db-nova-cell0 db-nova-cell1 db-neutron db-cinder db-placement; do
  echo -n "$db: "
  oc get galera $db -n shared-nothing-ra-default \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
  echo
done
```

3. Verify all RabbitMQ clusters are Ready:

```bash
for mq in rabbit-keystone rabbit-nova-cell0 rabbit-nova-cell1 rabbit-neutron rabbit-cinder rabbit-swift; do
  echo -n "$mq: "
  oc get rabbitmqcluster $mq -n shared-nothing-ra-default \
    -o jsonpath='{.status.conditions[?(@.type=="AllReplicasReady")].status}'
  echo
done
```

4. Verify all Memcached instances are Ready:

```bash
for mc in memcached-keystone memcached-nova memcached-glance memcached-neutron memcached-cinder memcached-swift; do
  echo -n "$mc: "
  oc get memcached $mc -n shared-nothing-ra-default \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
  echo
done
```

---

# Chapter 3. Configuring the Data Plane

This chapter describes how to configure and deploy the data plane nodes to complete the shared-nothing architecture deployment.

## 3.1. Prerequisites

Before deploying the data plane, ensure you have:

- Control plane deployment is complete and Ready
- Data plane nodes provisioned with RHEL 9.x
- Data plane nodes accessible via SSH
- Network connectivity between control plane and data plane nodes

## 3.2. Data Plane Node Services List

Create an OpenStackDataPlaneNodeSet CR to configure data plane nodes. The openstack-operator reconciles the OpenStackDataPlaneNodeSet CR when an OpenStackDataPlaneDeployment CR is created.

The following services are configured on data plane nodes:

```yaml
services:
- bootstrap
- configure-network
- validate-network
- install-os
- configure-os
- ssh-known-hosts
- run-os
- reboot-os
- install-certs
- ovn
- neutron-metadata
- libvirt
- nova
```

> **NOTE**
>
> Only the services in the services list are configured. Additional services can be added based on your requirements.

## 3.3. Deploying the OpenStackDataPlaneNodeSet CR

The OpenStackDataPlaneNodeSet CR defines the compute nodes that will host virtual machine instances.

### Procedure

1. Create a secret containing the libvirt password:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: libvirt-secret
  namespace: shared-nothing-ra-default
type: Opaque
stringData:
  LibvirtPassword: <password>
```

2. Create the network configuration template ConfigMap:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: network-config-template-ipam
  namespace: shared-nothing-ra-default
data:
  network_config_template: |
    ---
    network_config:
    - type: ovs_bridge
      name: {{ neutron_physical_bridge_name }}
      # ... network configuration
```

3. Create the OpenStackDataPlaneNodeSet CR:

> **NOTE**
>
> See [examples/dataplane.yaml](../examples/dataplane.yaml) for a complete example manifest.

```yaml
apiVersion: dataplane.openstack.org/v1beta1
kind: OpenStackDataPlaneNodeSet
metadata:
  name: openstack-edpm-ipam
  namespace: shared-nothing-ra-default
spec:
  env:
  - name: ANSIBLE_FORCE_COLOR
    value: "True"
  networkAttachments:
  - ctlplane
  preProvisioned: true
  services:
  - bootstrap
  - configure-network
  - validate-network
  - install-os
  - configure-os
  - ssh-known-hosts
  - run-os
  - reboot-os
  - install-certs
  - ovn
  - neutron-metadata
  - libvirt
  - nova
  nodeTemplate:
    ansible:
      ansibleUser: cloud-admin
      ansibleVars:
        edpm_network_config_hide_sensitive_logs: false
        edpm_network_config_template: |
          # Network configuration template
        neutron_physical_bridge_name: br-ex
        neutron_public_interface_name: eth0
    ansibleSSHPrivateKeySecret: dataplane-ansible-ssh-private-key-secret
    networks:
    - defaultRoute: true
      name: ctlplane
      subnetName: subnet1
    - name: internalapi
      subnetName: subnet1
    - name: storage
      subnetName: subnet1
    - name: tenant
      subnetName: subnet1
  nodes:
    edpm-compute-0:
      ansible:
        host: 192.168.122.100
      hostName: edpm-compute-0
    edpm-compute-1:
      ansible:
        host: 192.168.122.101
      hostName: edpm-compute-1
```

4. Apply the data plane configuration:

```bash
oc apply -f dataplane-nodeset.yaml
```

## 3.4. Deploying the OpenStackDataPlaneDeployment CR

The OpenStackDataPlaneDeployment CR triggers the deployment of services to the data plane nodes.

### Procedure

1. Create the OpenStackDataPlaneDeployment CR:

```yaml
apiVersion: dataplane.openstack.org/v1beta1
kind: OpenStackDataPlaneDeployment
metadata:
  name: edpm-deployment
  namespace: shared-nothing-ra-default
spec:
  nodeSets:
  - openstack-edpm-ipam
```

2. Apply the deployment:

```bash
oc apply -f dataplane-deployment.yaml
```

Or use the provided make target:

```bash
make kuttl-dataplane-deploy
```

3. Wait for the deployment to complete:

```bash
oc wait -n shared-nothing-ra-default openstackdataplanedeployment edpm-deployment \
  --for condition=Ready --timeout=600s
```

## 3.5. Validating the Data Plane Deployment

### Procedure

1. Verify the OpenStackDataPlaneDeployment is Ready:

```bash
oc get openstackdataplanedeployment edpm-deployment -n shared-nothing-ra-default \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
```

2. Verify the OpenStackDataPlaneNodeSet is Ready:

```bash
oc get openstackdataplanenodeset openstack-edpm-ipam -n shared-nothing-ra-default \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'
```

3. Discover compute hosts in Nova cells:

```bash
oc rsh -n shared-nothing-ra-default nova-cell0-conductor-0 \
  nova-manage cell_v2 discover_hosts --verbose
```

4. Verify compute services are registered:

```bash
oc exec -n shared-nothing-ra-default openstackclient -- \
  openstack compute service list
```

5. Verify network agents are registered:

```bash
oc exec -n shared-nothing-ra-default openstackclient -- \
  openstack network agent list
```

---

# Chapter 4. Validating the Deployment

This chapter describes how to validate the shared-nothing architecture deployment using infrastructure tests and integration tests.

## 4.1. Running Infrastructure Tests

The infrastructure tests validate that all shared-nothing components are properly deployed and Ready.

### Procedure

1. Run the control plane infrastructure tests:

```bash
make kuttl-controlplane-test
```

This validates:

- OpenStackControlPlane is Ready
- All Galera database instances are Ready:
  - `db-keystone`, `db-glance`, `db-nova-cell0`, `db-nova-cell1`, `db-neutron`, `db-cinder`, `db-placement`
- All RabbitMQ clusters are Ready:
  - `rabbit-keystone`, `rabbit-nova-cell0`, `rabbit-nova-cell1`, `rabbit-neutron`, `rabbit-cinder`, `rabbit-swift`
- All Memcached instances are Ready:
  - `memcached-keystone`, `memcached-nova`, `memcached-glance`, `memcached-neutron`, `memcached-cinder`, `memcached-swift`

2. Run the data plane infrastructure tests:

```bash
make kuttl-dataplane-test
```

This validates:

- OpenStackDataPlaneDeployment is Ready
- OpenStackDataPlaneNodeSet is Ready

3. Run all infrastructure tests:

```bash
make kuttl-test-run
```

## 4.2. Running Integration Tests with Tempest

The Tempest integration tests validate end-to-end OpenStack functionality.

### Procedure

1. Run the Tempest tests:

```bash
make kuttl-tempest-test
```

The Tempest test suite performs the following steps:

1. **Resource Creation**: Creates OpenStack resources:
   - Cirros image
   - m1.small flavor
   - Private and public networks
   - Router with external gateway
   - Security group with ICMP and SSH rules
   - Test instance with floating IP

2. **Instance Verification**: Validates instance is ACTIVE and reachable

3. **Cleanup**: Deletes the test instance and floating IP

4. **Tempest Smoke Tests**: Runs comprehensive smoke tests to validate OpenStack API functionality

5. **Tempest Cleanup**: Removes the Tempest CR and pod

> **NOTE**
>
> Tempest smoke tests can take 10-30+ minutes to complete. The test timeout is set to 40 minutes.

2. View Tempest test results:

```bash
oc logs -n shared-nothing-ra-default tempest-tests-tempest
```

---

# Appendix A. Example Manifests

Complete example manifests are provided in the `examples/` directory:

| File | Description |
|------|-------------|
| [examples/controlplane.yaml](../examples/controlplane.yaml) | Complete OpenStackControlPlane CR with shared-nothing infrastructure |
| [examples/dataplane.yaml](../examples/dataplane.yaml) | Complete data plane configuration including NodeSet and Deployment CRs |

To generate fresh examples from the kustomize definitions:

```bash
make generate-examples
```

---

# Appendix B. References

1. Mirantis. "Scaling OpenStack With a Shared-Nothing Architecture" - https://www.mirantis.com/blog/scaling-openstack-shared-nothing-architecture/

2. CERN TechBlog. "10 Years of OpenStack at CERN - Part 2" - https://techblog.web.cern.ch/techblog/post/10-years-of-openstack-at-cern-part-2/

3. ANSSI. "Recommandations de Sécurité Relatives au Déploiement d'une Infrastructure OpenStack pour un Service IaaS SecNumCloud" - https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-openstack_v1-0.pdf

4. Red Hat. "A Modernized Deployment Mechanism for Red Hat OpenStack Services on OpenShift" - https://www.redhat.com/en/blog/modernized-deployment-mechanism-red-hat-openstack-services-openshift

5. OpenStack. "Nova Cells v2 Administration Guide" - https://docs.openstack.org/nova/latest/admin/cells.html

6. CERN Cloud Architecture Update - https://superuser.openinfra.org/articles/cern-cloud-architecture-update/

7. OpenStack Large Scale SIG - https://wiki.openstack.org/wiki/Large_Scale_SIG

8. Red Hat OpenStack Services on OpenShift 18.0 Documentation - https://docs.redhat.com/en/documentation/red_hat_openstack_services_on_openshift/18.0


# Shared-Nothing Reference Architecture for Red Hat OpenStack Services on OpenShift

This repository demonstrates deploying OpenStack at scale using a **shared-nothing architecture** with Red Hat OpenStack Services on OpenShift (RHOSO). The shared-nothing pattern eliminates performance bottlenecks and single points of failure by providing each OpenStack service with its own dedicated database, message queue, and caching layer.

## Architecture Overview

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

## Why Shared-Nothing Architecture?

Traditional OpenStack deployments share infrastructure components across all services:

- **One MariaDB cluster** serving Keystone, Nova, Neutron, Glance, Cinder, etc.
- **Shared RabbitMQ** for all inter-service messaging
- **Centralized Memcached** for token caching and sessions

This approach creates performance bottlenecks at scale. When Nova experiences database query contention during mass instance creation, all other services suffer latency degradation. A single RabbitMQ cluster becomes a throughput bottleneck, with operators reporting consistent CPU saturation at 2,000+ hypervisors[^1].

The shared-nothing pattern inverts this design: **each OpenStack service gets its own dedicated infrastructure**.

### Lessons from CERN: Why Clustering Failed at Scale

CERN's experience scaling OpenStack from 2 cells to 75 cells with 8,000+ compute nodes provides concrete evidence for the shared-nothing approach[^2]. Their initial architecture used high-availability clusters for RabbitMQ and databases, but this created significant operational challenges:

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

Instead of clustering, they run **standalone database and RabbitMQ instances per cell**, accepting that individual instance failure is preferable to cluster-wide failures that cascade across the infrastructure. Today, their 75 cells are supported by 115 independent MySQL instances[^2].

### Benefits

| Benefit | Description |
|---------|-------------|
| **Performance Isolation** | Nova's database spikes don't affect Glance. Neutron's messaging load doesn't contend with Cinder's volume operations. |
| **Horizontal Scalability** | When a service reaches limits, scale that service independently. No shared infrastructure upgrades required. |
| **Fault Isolation** | Database failures in Nova don't cascade to authentication. RabbitMQ failures are service-specific. |
| **Smaller Failure Domains** | Issues affect only one service or cell, not the entire cloud. CERN reports "too many eggs in the same basket" was a key lesson[^2]. |
| **Operational Simplicity** | Scale individual components without touching others. No complex cluster recovery procedures. |

## Service-to-Infrastructure Mapping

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

### Caching (Memcached)

| Service | Memcached Instance | Purpose |
|---------|-------------------|---------|
| Keystone | `memcached-keystone` | Token caching |
| Nova | `memcached-nova` | Instance/flavor caching |
| Glance | `memcached-glance` | Image metadata caching |
| Neutron | `memcached-neutron` | Network configuration caching |
| Cinder | `memcached-cinder` | Volume metadata caching |

## ANSSI SecNumCloud Compliance

This architecture aligns with **ANSSI SecNumCloud requirements** for cloud infrastructure security[^3]:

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

## Directory Structure

```
kuttl/test-suites/default/
├── config.yaml                    # Kuttl test configuration
├── controlplane/                  # Control plane deployment manifests
│   ├── kustomization.yaml
│   ├── namespace.yaml
│   ├── infra.yaml                # Base OpenStackControlPlane
│   ├── keystone.yaml             # Keystone + dedicated db/rabbit/memcached
│   ├── glance.yaml               # Glance + dedicated db/memcached
│   ├── nova.yaml                 # Nova cells + dedicated db/rabbit/memcached
│   ├── neutron.yaml              # Neutron + dedicated db/rabbit/memcached
│   ├── cinder.yaml               # Cinder + dedicated db/rabbit/memcached
│   ├── placement.yaml            # Placement + dedicated db
│   ├── ovn.yaml                  # OVN networking
│   └── netattach/                # Network attachment definitions
├── controlplane_tests/           # Kuttl assertions for control plane
│   ├── 00-assert.yaml           # Assert controlplane Ready
│   └── 01-assert.yaml           # Assert shared-nothing infrastructure
├── dataplane/                    # Data plane deployment manifests
│   ├── kustomization.yaml
│   ├── dataplane.yaml           # OpenStackDataPlaneNodeSet (2 nodes)
│   └── 25-nova-extra.conf       # Nova extra configuration
├── dataplane_tests/             # Kuttl assertions for data plane
│   └── 00-assert.yaml           # Assert dataplane Ready
├── tempest_tests/               # Tempest integration tests
│   ├── 00-install.yaml         # Create OpenStack resources (image, flavor, networks, instance)
│   ├── 00-assert.yaml          # Verify instance creation
│   ├── 01-install.yaml         # Delete test instance
│   ├── 01-assert.yaml          # Verify instance deletion
│   ├── 02-install.yaml         # Apply Tempest CR
│   ├── 02-assert.yaml          # Verify Tempest tests completed successfully
│   ├── 03-install.yaml         # Clean up Tempest CR
│   └── 03-assert.yaml          # Verify cleanup
└── output/                      # Test artifacts
```

## Deployment

### Prerequisites

- OpenShift 4.16+ cluster
- Required operators installed:
  - OpenStack Operator
  - NMState Operator
  - MetalLB Operator
  - Cert-manager Operator
- Pre-provisioned compute nodes (for dataplane)

### Deploy Control Plane Only

```bash
make kuttl-controlplane-deploy
```

This deploys all control plane services with their dedicated infrastructure and waits for the `OpenStackControlPlane` to reach Ready status.

### Deploy Data Plane Only

```bash
make kuttl-dataplane-deploy
```

Deploys the 2-node data plane configuration and waits for `OpenStackDataPlaneDeployment` to reach Ready status.

### Deploy Both (Full Stack)

```bash
make kuttl-test-prep
```

Deploys control plane first, waits for Ready, then deploys data plane.

### Run Tests

```bash
# Run all tests
make kuttl-test-run

# Run control plane tests only
make kuttl-controlplane-test

# Run data plane tests only
make kuttl-dataplane-test

# Run Tempest integration tests only
make kuttl-tempest-test

# Full deployment + tests
make kuttl-test
```

**Tempest Tests**: The `tempest_tests` suite validates end-to-end OpenStack functionality by:
1. Creating OpenStack resources (cirros image, m1.small flavor, networks, router, security group, test instance)
2. Verifying instance creation and connectivity
3. Cleaning up test resources
4. Running Tempest smoke tests to validate the OpenStack deployment
5. Cleaning up Tempest resources

These tests ensure that the shared-nothing architecture deployment is fully functional and can successfully provision and manage compute instances.

### Cleanup

```bash
make kuttl-test-cleanup
```

## Customization

### Adjusting Timeouts

```bash
# Control plane timeout (default 300s)
make kuttl-controlplane-deploy CONTROLPLANE_TIMEOUT=600s

# Data plane timeout (default 600s)
make kuttl-dataplane-deploy DATAPLANE_TIMEOUT=900s
```

### Using a Different Test Suite

```bash
make kuttl-test KUTTL_SUITE=production
```

## Testing the Shared-Nothing Architecture

### Infrastructure Tests

The kuttl tests in `controlplane_tests/01-assert.yaml` verify that:

1. **Each Galera database cluster is Ready**:
   - `db-keystone`, `db-glance`, `db-nova-cell0`, `db-nova-cell1`, `db-neutron`, `db-cinder`, `db-placement`

2. **Each RabbitMQ cluster is Ready**:
   - `rabbit-keystone`, `rabbit-nova-cell0`, `rabbit-nova-cell1`, `rabbit-neutron`, `rabbit-cinder`

3. **Each Memcached instance is Ready**:
   - `memcached-keystone`, `memcached-nova`, `memcached-glance`, `memcached-neutron`, `memcached-cinder`

This validates that the shared-nothing architecture is correctly deployed with isolated infrastructure per service.

### Integration Tests

The `tempest_tests` suite provides end-to-end validation:

1. **Resource Creation**: Creates and verifies OpenStack resources (image, flavor, networks, router, security group, instance)
2. **Instance Management**: Validates instance lifecycle operations (create, verify, delete)
3. **Tempest Smoke Tests**: Runs comprehensive smoke tests to validate OpenStack API functionality
4. **Cleanup**: Ensures proper resource cleanup after test execution

These tests ensure that the shared-nothing architecture deployment is fully functional and can successfully provision and manage compute instances.

## References

[^1]: Mirantis. "Scaling OpenStack With a Shared-Nothing Architecture" - https://www.mirantis.com/blog/scaling-openstack-shared-nothing-architecture/

[^2]: CERN TechBlog. "10 Years of OpenStack at CERN - Part 2" - https://techblog.web.cern.ch/techblog/post/10-years-of-openstack-at-cern-part-2/

[^3]: ANSSI. "Recommandations de Sécurité Relatives au Déploiement d'une Infrastructure OpenStack pour un Service IaaS SecNumCloud" - https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-openstack_v1-0.pdf

[^4]: Red Hat. "A Modernized Deployment Mechanism for Red Hat OpenStack Services on OpenShift" - https://www.redhat.com/en/blog/modernized-deployment-mechanism-red-hat-openstack-services-openshift

[^5]: OpenStack. "Nova Cells v2 Administration Guide" - https://docs.openstack.org/nova/latest/admin/cells.html

## Troubleshooting

See [docs/troubleshooting.md](docs/troubleshooting.md) for common issues and solutions, including:

- MetalLB LoadBalancer services unreachable from external hosts
- Dataplane NodeSet IP reservation and DNS issues
- Network configuration and OVN routing problems

## Additional Resources

- [OpenStack K8s Operators](https://github.com/openstack-k8s-operators/) - RHOSO operator repositories
- [RHOSO 18.0 Documentation](https://docs.redhat.com/en/documentation/red_hat_openstack_services_on_openshift/18.0) - Official deployment guides
- [CERN Cloud Architecture Update](https://superuser.openinfra.org/articles/cern-cloud-architecture-update/) - CERN's detailed architecture overview
- [OpenStack Large Scale SIG](https://wiki.openstack.org/wiki/Large_Scale_SIG) - Community resources for large-scale deployments

## License

This reference architecture is provided as-is for demonstration purposes.


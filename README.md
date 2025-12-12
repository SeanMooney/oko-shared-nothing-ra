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

Traditional OpenStack deployments share infrastructure components across all services, creating performance bottlenecks at scale. The shared-nothing pattern inverts this design: **each OpenStack service gets its own dedicated infrastructure**.

**Key Benefits:**
- **Performance Isolation**: Service database spikes don't affect other services
- **Horizontal Scalability**: Scale services independently without shared infrastructure upgrades
- **Fault Isolation**: Failures are service-specific, not cluster-wide
- **ANSSI SecNumCloud Compliance**: Meets R32 (database isolation), R33 (cache isolation), and R34/R47 (messaging isolation) requirements

For detailed information on the architecture, benefits, and lessons learned from CERN's experience scaling to 75 cells with 8,000+ compute nodes, see the [complete documentation](docs/shared-nothing-ra.md).

## Quick Start

### Prerequisites

- OpenShift 4.16+ cluster
- Required operators installed:
  - OpenStack Operator
  - NMState Operator
  - MetalLB Operator
  - Cert-manager Operator
- Pre-provisioned compute nodes (for dataplane)

### Deploy Full Stack

```bash
# Deploy control plane and data plane
make kuttl-test-prep

# Run all tests
make kuttl-test-run
```

### Individual Components

```bash
# Deploy control plane only
make kuttl-controlplane-deploy

# Deploy data plane only
make kuttl-dataplane-deploy

# Run specific tests
make kuttl-controlplane-test
make kuttl-dataplane-test
make kuttl-tempest-test

# Cleanup
make kuttl-test-cleanup
```

### Generate Example Manifests

```bash
# Generate example CRs from kustomize definitions
make generate-examples
```

Generated examples are available in the `examples/` directory.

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
│   ├── 00-install.yaml         # Create OpenStack resources
│   ├── 00-assert.yaml          # Verify instance creation
│   ├── 01-install.yaml         # Delete test instance
│   ├── 01-assert.yaml          # Verify instance deletion
│   ├── 02-install.yaml         # Apply Tempest CR
│   ├── 02-assert.yaml          # Verify Tempest tests completed
│   ├── 03-install.yaml         # Clean up Tempest CR
│   └── 03-assert.yaml          # Verify cleanup
└── output/                      # Test artifacts
```

## Documentation

- **[Complete Deployment Guide](docs/shared-nothing-ra.md)** - Comprehensive documentation following Red Hat style, including:
  - Architecture overview and benefits
  - Step-by-step control plane configuration
  - Step-by-step data plane configuration
  - Validation and testing procedures
  - Example manifests

- **[Troubleshooting Guide](docs/troubleshooting.md)** - Common issues and solutions

## References

- Mirantis. "Scaling OpenStack With a Shared-Nothing Architecture" - https://www.mirantis.com/blog/scaling-openstack-shared-nothing-architecture/
- CERN TechBlog. "10 Years of OpenStack at CERN - Part 2" - https://techblog.web.cern.ch/techblog/post/10-years-of-openstack-at-cern-part-2/
- ANSSI SecNumCloud Requirements - https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-openstack_v1-0.pdf
- [Red Hat OpenStack Services on OpenShift 18.0 Documentation](https://docs.redhat.com/en/documentation/red_hat_openstack_services_on_openshift/18.0)

## License

This reference architecture is provided as-is for demonstration purposes.

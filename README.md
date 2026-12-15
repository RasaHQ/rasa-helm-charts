# Rasa Helm Chart Library for Kubernetes

[![Contributor Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.1-4baaaa.svg)](code_of_conduct.md)
![CodeRabbit Pull Request Reviews](https://img.shields.io/coderabbit/prs/github/RasaHQ/rasa-helm-charts?utm_source=oss&utm_medium=github&utm_campaign=RasaHQ%2Frasa-helm-charts&labelColor=171717&color=FF570A&link=https%3A%2F%2Fcoderabbit.ai&label=CodeRabbit+Reviews)

Rasa Studio and Rasa Pro, ready to launch on Kubernetes using [Helm](https://helm.sh).

| Chart | What it deploys |
|---|---|
| [Rasa Studio](https://helm.rasa.com/charts/studio/) (`studio`) | The Studio app, with Rasa Pro included by default |
| [Rasa Pro](https://helm.rasa.com/charts/rasa/) (`rasa`) | The Rasa Pro server on its own |
| [Operator Kits](https://helm.rasa.com/charts/op-kits/) (`op-kits`) | PostgreSQL, Kafka and Valkey resources for operators already installed in your cluster |

**Upgrading from 2.x?** Version 3.0.0 of the `studio` and `rasa` charts has breaking changes. Follow the migration guide before you upgrade: [Rasa Studio](charts/studio/MIGRATION.md) · [Rasa Pro](charts/rasa/MIGRATION.md).

## License

By installing and using this software, you agree to be bound by the terms and conditions of the End-User License Agreement (EULA) available on [rasa.com](https://rasa.com/eula). Please review the EULA carefully before proceeding.

## TL;DR

You can install charts from either the GitHub Helm repository or the OCI registry.

Rasa Pro and Rasa Studio need a valid license key, and each chart needs a values file with your settings. Refer to the documentation for each chart for setup instructions: [Rasa Pro](https://helm.rasa.com/charts/rasa/) · [Rasa Studio](https://helm.rasa.com/charts/studio/).

```bash
# From GitHub Helm repository
helm repo add rasa https://helm.rasa.com/charts && helm repo update
helm install <your release name> rasa/studio -f values.yaml
helm install <your release name> rasa/rasa -f values.yaml

# From OCI registry
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio -f values.yaml
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/rasa -f values.yaml
```

## Before you begin

### Prerequisites

- Kubernetes 1.31+ (Operator Kits: 1.23+)
- Helm 3.10+ or Helm 4

### Setup a Kubernetes Cluster

For setting up Kubernetes on other cloud platforms or bare-metal servers refer to the Kubernetes [getting started guide](https://kubernetes.io/docs/getting-started-guides/).

### Install Helm

Helm is a tool for managing Kubernetes charts. Charts are packages of pre-configured Kubernetes resources.

To install Helm, refer to the [Helm install guide](https://github.com/helm/helm#install) and ensure that the `helm` binary is in the `PATH` of your shell.

### Using Helm

Once Helm is installed, you can deploy Rasa charts into a Kubernetes cluster.

Please refer to the [Quick Start guide](https://helm.sh/docs/intro/quickstart/) for a quick start, or the [Using Helm Guide](https://helm.sh/docs/intro/using_helm/) for detailed instructions.

#### Install from GitHub Helm repository

```bash
helm repo add rasa https://helm.rasa.com/charts
helm repo update

# Latest version
helm install <your release name> rasa/studio -f values.yaml
helm install <your release name> rasa/rasa -f values.yaml

# Specific version
helm install <your release name> rasa/studio --version <desired version> -f values.yaml
helm install <your release name> rasa/rasa --version <desired version> -f values.yaml
```

#### Install from OCI registry

```bash
# Latest version
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio -f values.yaml
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/rasa -f values.yaml

# Specific version
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/studio --version <desired version> -f values.yaml
helm install <your release name> oci://europe-west3-docker.pkg.dev/rasa-releases/helm-charts/rasa --version <desired version> -f values.yaml
```

## Contributing

We'd love to have you contribute! Please refer to our [contribution guidelines](CONTRIBUTING.md) for details.

## Other Rasa Products

You can find our older Helm charts for other Rasa products here:

- [Rasa Open Source](https://github.com/RasaHQ/helm-charts/tree/main/charts/rasa)
- [Rasa Action Server](https://github.com/RasaHQ/helm-charts/tree/main/charts/rasa-action-server)
- [Rasa X/Enterprise](https://github.com/RasaHQ/rasa-x-helm)
- [Duckling](https://github.com/RasaHQ/helm-charts/tree/main/charts/duckling)

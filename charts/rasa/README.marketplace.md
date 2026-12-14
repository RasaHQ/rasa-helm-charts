# rasa

[AWS Marketplace](https://aws.amazon.com/marketplace)-specific Rasa Pro Helm chart for EKS

## Prerequisites

- [AWS License Manager](https://aws.amazon.com/license-manager/) enabled in the AWS account where Rasa Pro was purchased on AWS Marketplace.
- [Amazon EKS](https://aws.amazon.com/eks/) cluster with Kubernetes 1.31+ and an [IAM OIDC](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html) provider, in the same AWS account as above.
- [AWS CLI](https://aws.amazon.com/cli/) and [eksctl](https://eksctl.io/) installed, and configured to access the AWS account.
- [kubectl](https://kubernetes.io/docs/reference/kubectl/) installed and configured to access the EKS cluster.
- [Helm CLI](https://helm.sh/docs/intro/install/) installed with version 3.8.0 or above.
- Appropriate IAM role bound to the Rasa Pro service account ([see below](#service-account)).
- Valid Rasa Pro license key ([see below](#rasa-pro-license)).

### Service Account

Use the following command to create a Kubernetes service account:

```shell
kubectl create namespace rasa

eksctl create iamserviceaccount \
    --name rasa \
    --namespace rasa \
    --cluster <ENTER_YOUR_CLUSTER_NAME_HERE> \
    --attach-policy-arn arn:aws:iam::aws:policy/AWSMarketplaceMeteringFullAccess \
    --attach-policy-arn arn:aws:iam::aws:policy/AWSMarketplaceMeteringRegisterUsage \
    --attach-policy-arn arn:aws:iam::aws:policy/service-role/AWSLicenseManagerConsumptionPolicy \
    --approve \
    --override-existing-serviceaccounts
```

Add any additional policy ARNs to this service account in order to grant access to any AWS services that your Rasa Pro deployment may depend on (e.g. [S3](https://aws.amazon.com/s3/), [MSK](https://aws.amazon.com/msk/), [RDS](https://aws.amazon.com/rds/)).

### Secrets

First, acquire a valid Rasa Pro license key from the Rasa team through the AWS Marketplace.
Next, generate a JWT secret and auth token for the Rasa Pro API.
Finally, use the following command to store them as a Kubernetes secret in your Amazon EKS cluster:

```shell
kubectl create secret generic rasa-secrets --namespace rasa \
  --from-literal=RASA_LICENSE="<YOUR_LICENSE_KEY>" \
  --from-literal=JWT_SECRET="<YOUR_JWT_SECRET>" \
  --from-literal=AUTH_TOKEN="<YOUR_AUTH_TOKEN>"
```

## Installation

Use the following command from inside the Helm chart directory to launch this software by installing a Helm chart on your Amazon EKS cluster.

```shell
helm install rasa --namespace rasa ./
```

Configure your model providers, channels and stores under `rasa.integrations` in your values file. It is rendered to `/app/integrations.yml` in the Rasa Pro container.

## Upgrading from 2.x

Version 3.0.0 of this chart deploys only the Rasa Pro server: Rasa Pro Services, Duckling and the action server are no longer part of the chart, and most settings moved from `rasa.*` to the top level of the values file.

### Point the chart at your existing secret keys

The chart now reads different key names from the `rasa-secrets` secret by default:

| 2.x key | 3.x default key |
|---|---|
| `rasaProLicense` | `RASA_LICENSE` |
| `authToken` | `AUTH_TOKEN` |
| `jwtSecret` | `JWT_SECRET` |

Your existing secret does not need to change. Instead, tell the chart to keep using the 2.x key names by adding the following to the values file you upgrade with, otherwise the Rasa Pro pod fails to start with `CreateContainerConfigError`:

```yaml
rasa:
  license:
    secretName: rasa-secrets
    secretKey: rasaProLicense
  authToken:
    secretName: rasa-secrets
    secretKey: authToken
  jwtSecret:
    secretName: rasa-secrets
    secretKey: jwtSecret
```

### Upgrade the release

The Deployment selector also changed, so `helm upgrade` fails on an existing release. Delete the Deployment first (this causes downtime), then upgrade:

```shell
kubectl delete deployment rasa-rasa-marketplace -n rasa
helm upgrade rasa --namespace rasa ./ -f <YOUR_VALUES_FILE>
```

See the [migration guide](https://github.com/RasaHQ/rasa-helm-charts/blob/main/charts/rasa/MIGRATION.md) for every renamed and removed setting.

## Advanced Configuration

Please refer to the [official Rasa documentation](https://helm.rasa.com/charts/rasa/).

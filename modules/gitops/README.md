# gitops

Installs ArgoCD and one root Application pointing at the GitOps repository.

The only thing Terraform puts inside the cluster. Everything else — ingress,
cert-manager, external-secrets, monitoring, KEDA, argo-rollouts, the apps — is
an ArgoCD Application in `Jimag-GitOps`.

## Usage

The helm provider is configured in the root from SSM values published by the
platform layer:

```hcl
provider "helm" {
  kubernetes = {
    host                   = data.aws_ssm_parameter.cluster_endpoint.value
    cluster_ca_certificate = base64decode(data.aws_ssm_parameter.cluster_ca.value)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", data.aws_ssm_parameter.cluster_name.value]
    }
  }
}

module "gitops" {
  source = "../../../../modules/gitops"

  name_prefix       = "jimag-prod"
  environment       = "prod"
  high_availability = true
}
```

## Inputs

| Name | Default |
|---|---|
| `name_prefix` | required |
| `environment` | required |
| `argocd_chart_version` | `7.7.11` |
| `argocd_apps_chart_version` | `2.0.2` |
| `gitops_repo_url` | Jimag-GitOps |
| `gitops_target_revision` | `main` |
| `gitops_path` | `envs/<environment>` |
| `high_availability` | `false` |
| `server_service_type` | `ClusterIP` |

## Outputs

`argocd_namespace`, `argocd_chart_version`, `root_application_name`,
`gitops_path`

## Notes

- Separate root from `platform` on purpose. The helm provider must be configured
  from the cluster endpoint and CA; doing that from resources created in the
  same apply isn't reliable on a clean run. Reading them from SSM makes them
  known at plan time.
- The root Application is a Helm release, not a `kubernetes_manifest`.
  `kubernetes_manifest` needs the CRD present at *plan* time, which it isn't on
  a clean build — that's what the old `enable_argo_bootstrap` toggle worked
  around.
- ServiceMonitors are disabled at bootstrap. Their CRD ships with
  kube-prometheus-stack, which ArgoCD installs, so it doesn't exist yet. The
  GitOps repo turns them on afterwards.
- Values are generated with `yamlencode` rather than kept in a YAML file. A
  hand-written values file can contain a duplicate key where the second wins
  silently — which is what happened to `server:` in the previous setup, quietly
  discarding the service type.
- The root Application has no finalizer, so deleting it doesn't cascade into
  deleting everything it manages.
- ArgoCD needs no repository credential while `Jimag-GitOps` is public. For the
  private-repo path see
  [Jimag-GitOps/docs/argocd-repository-access.md](https://github.com/Jimag-Dev-Org/Jimag-GitOps/blob/main/docs/argocd-repository-access.md).

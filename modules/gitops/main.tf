# ArgoCD, and the one root Application that points it at the GitOps repository.
#
# This is the only thing Terraform installs into the cluster. Everything else --
# ingress, cert-manager, external-secrets, monitoring, KEDA, argo-rollouts and
# the applications -- is an ArgoCD Application in Jimag-GitOps.
#
# A separate root from platform/ on purpose: the helm provider has to be
# configured from the cluster endpoint and CA, and configuring a provider from
# resources created in the same apply is not reliable on a clean run. This layer
# reads them from SSM with data sources, so they are known at plan time.

locals {
  gitops_path = coalesce(var.gitops_path, "envs/${var.environment}")

  # Values are generated rather than read from a YAML file. A hand-written
  # values file can silently contain a duplicate key, where the second
  # occurrence wins and the first is discarded with no error.
  argocd_values = {
    global = {
      domain = ""
    }

    configs = {
      params = {
        # TLS is terminated at the ingress; running the server insecure behind
        # it avoids a redirect loop.
        "server.insecure" = true
      }
    }

    server = {
      service = {
        type = var.server_service_type
      }
      # The ingress for the ArgoCD UI is defined in the GitOps repository, not
      # here, so that it follows the same review path as everything else.
      ingress = {
        enabled = false
      }
      replicas = var.high_availability ? 2 : 1
      metrics = {
        enabled = true
        # kube-prometheus-stack is installed BY ArgoCD, so the ServiceMonitor
        # CRD does not exist at bootstrap. The GitOps repo enables these once
        # the operator is running.
        serviceMonitor = { enabled = false }
      }
    }

    controller = {
      replicas = var.high_availability ? 2 : 1
      metrics = {
        enabled        = true
        serviceMonitor = { enabled = false }
      }
    }

    repoServer = {
      replicas = var.high_availability ? 2 : 1
      metrics = {
        enabled        = true
        serviceMonitor = { enabled = false }
      }
    }

    applicationSet = {
      replicas = var.high_availability ? 2 : 1
      metrics = {
        enabled        = true
        serviceMonitor = { enabled = false }
      }
    }

    redis-ha = {
      enabled = var.high_availability
    }

    redis = {
      enabled = !var.high_availability
    }
  }
}

resource "helm_release" "argocd" {
  name             = "argo-cd"
  namespace        = "argocd"
  create_namespace = true

  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  values = [yamlencode(local.argocd_values)]

  # The root Application below is applied through a chart that creates an
  # Application CRD, so the CRD must exist first.
  wait    = true
  timeout = 900
}

# The app-of-apps entry point.
#
# Delivered as a Helm release rather than a kubernetes_manifest resource:
# kubernetes_manifest requires the CRD to be present at PLAN time, which it is
# not on a clean build. That limitation is why the previous design needed an
# enable_argo_bootstrap toggle and a second apply.
resource "helm_release" "root_app" {
  name      = "${var.name_prefix}-root"
  namespace = helm_release.argocd.namespace

  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version

  # argocd-apps 2.x takes a map keyed by Application name. The 1.x list form
  # still renders, but names the Application after its index ("0"), which the
  # API server rejects.
  values = [yamlencode({
    applications = {
      "${var.name_prefix}-root" = {
        namespace = helm_release.argocd.namespace
        # Deleting the root Application must not cascade into deleting every
        # application it manages.
        finalizers = []
        project    = "default"
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_target_revision
          path           = local.gitops_path
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = helm_release.argocd.namespace
        }
        syncPolicy = {
          automated = {
            prune    = true
            selfHeal = true
          }
          syncOptions = ["CreateNamespace=true"]
          # Resources whose CRD arrives with a child Application in an earlier
          # wave fail on the first pass: ArgoCD does not wait for a child app
          # to be healthy before the next wave. Retry until the CRDs exist.
          retry = {
            limit = 10
            backoff = {
              duration    = "30s"
              factor      = 2
              maxDuration = "5m"
            }
          }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}

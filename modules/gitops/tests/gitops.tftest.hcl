mock_provider "helm" {}

variables {
  name_prefix = "jimag-test"
  environment = "dev"
}

run "chart_versions_are_pinned" {
  command = plan

  assert {
    condition     = helm_release.argocd.version == var.argocd_chart_version
    error_message = "The argo-cd chart version is not pinned."
  }

  assert {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.argocd_chart_version))
    error_message = "argocd_chart_version is not an exact version; an unpinned chart upgrades itself on the next apply."
  }
}

run "root_application_points_at_the_environment_path" {
  command = plan

  assert {
    condition     = local.gitops_path == "envs/dev"
    error_message = "The root Application does not target this environment's path."
  }
}

run "an_explicit_path_overrides_the_convention" {
  command = plan

  variables {
    gitops_path = "bootstrap/prod"
  }

  assert {
    condition     = local.gitops_path == "bootstrap/prod"
    error_message = "An explicit gitops_path was ignored."
  }
}

# The ServiceMonitor CRD arrives with kube-prometheus-stack, which ArgoCD itself
# installs. Enabling these at bootstrap fails because the CRD does not exist yet.
run "service_monitors_are_off_at_bootstrap" {
  command = plan

  assert {
    condition = alltrue([
      for component in ["server", "controller", "repoServer", "applicationSet"] :
      local.argocd_values[component].metrics.serviceMonitor.enabled == false
    ])
    error_message = "A ServiceMonitor is enabled at bootstrap, before the CRD exists."
  }

  assert {
    condition = alltrue([
      for component in ["server", "controller", "repoServer", "applicationSet"] :
      local.argocd_values[component].metrics.enabled == true
    ])
    error_message = "Metrics are disabled; the endpoints should exist even before anything scrapes them."
  }
}

run "high_availability_scales_components_and_swaps_redis" {
  command = plan

  variables {
    high_availability = true
  }

  assert {
    condition     = local.argocd_values.controller.replicas == 2
    error_message = "HA did not scale the application controller."
  }

  assert {
    condition     = local.argocd_values["redis-ha"].enabled == true && local.argocd_values.redis.enabled == false
    error_message = "HA did not swap single redis for redis-ha."
  }
}

# The UI on a public load balancer by default would be an unpleasant surprise.
run "the_api_server_is_not_internet_facing_by_default" {
  command = plan

  assert {
    condition     = local.argocd_values.server.service.type == "ClusterIP"
    error_message = "The ArgoCD server defaults to something other than ClusterIP."
  }
}

run "an_invalid_service_type_is_rejected" {
  command = plan

  variables {
    server_service_type = "ExternalName"
  }

  expect_failures = [var.server_service_type]
}

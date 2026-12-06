# Class 5 (Kubernetes with GKE): a small, ZONAL (not regional -> cheaper,
# one control plane) cluster with a single small node pool. This is a
# classroom cluster: e2-small nodes, no autoscaling to a large max, so
# nobody accidentally burns budget.

resource "google_container_cluster" "this" {
  name     = var.name
  location = var.zone

  # We manage the node pool separately (below) so we can size/label it
  # explicitly instead of using the GKE-managed default pool.
  remove_default_node_pool = true
  initial_node_count       = 1

  network    = var.network_id
  subnetwork = var.subnetwork_id

  # Classroom cluster: keep the API reachable without extra networking setup.
  deletion_protection = false

  release_channel {
    channel = "REGULAR"
  }

  # Trabajo final: Workload Identity, para que los pods usen una cuenta de
  # servicio de GCP sin claves JSON. Apagado por defecto (clases 5-8).
  dynamic "workload_identity_config" {
    for_each = var.workload_pool == "" ? [] : [var.workload_pool]
    content {
      workload_pool = workload_identity_config.value
    }
  }
}

resource "google_container_node_pool" "primary" {
  name     = "${var.name}-pool"
  cluster  = google_container_cluster.this.name
  location = var.zone

  node_count = var.node_count

  node_config {
    machine_type = var.machine_type
    disk_size_gb = 30
    disk_type    = "pd-standard"

    oauth_scopes = [
      "https://www.googleapis.com/auth/cloud-platform",
    ]

    labels = {
      environment = var.environment
      managed_by  = "opentofu"
    }

    # Con Workload Identity los pods piden credenciales al metadata server de GKE.
    dynamic "workload_metadata_config" {
      for_each = var.workload_pool == "" ? [] : [1]
      content {
        mode = "GKE_METADATA"
      }
    }
  }

  autoscaling {
    min_node_count = var.min_node_count
    max_node_count = var.max_node_count
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }
}

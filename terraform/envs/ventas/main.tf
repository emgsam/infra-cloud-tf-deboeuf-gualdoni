# Trabajo final (Grupo 6): infraestructura del servicio "Accesorios que faltan".
#
#   cd terraform/envs/ventas
#   cp ventas.tfvars.example ventas.tfvars        # completar project_id y, si se quiere, billing_account
#   tofu init -backend-config="bucket=<PROJECT_ID>-tfstate"
#   tofu apply -var-file=ventas.tfvars
#
# Crea: red propia, cluster GKE zonal con Workload Identity, bucket para datos y
# modelos, la cuenta de servicio que usan los pods, el acceso de GitHub Actions
# por OIDC (un provider para ESTE repo dentro del pool del lab de la clase 4) y,
# opcional, la alerta de presupuesto. Todo lleva el sufijo -emi porque el proyecto
# se comparte con los labs de Walter.
#
# Lo que NO crea (ya existe en el proyecto desde los labs): el repositorio de
# Artifact Registry infra-cloud-template, el pool github-pool y las cuentas
# infra-deployer / app-deployer.

terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region

  # La API de presupuestos pide un proyecto de cuota explícito.
  user_project_override = true
  billing_project       = var.project_id
}

data "google_project" "this" {}

locals {
  nombre    = "ventas-${var.sufijo}"
  namespace = "ventas"
  # Cuentas de Kubernetes que pueden actuar como la cuenta de servicio de los pods
  ksas = ["ventas-api", "ventas-jobs"]
}

resource "google_project_service" "apis" {
  for_each = toset(concat(
    ["container.googleapis.com", "storage.googleapis.com", "iamcredentials.googleapis.com"],
    var.billing_account == "" ? [] : ["billingbudgets.googleapis.com"],
  ))
  service            = each.value
  disable_on_destroy = false
}

# --- Red y cluster ------------------------------------------------------------

module "network" {
  source = "../../modules/network"

  name_prefix = local.nombre
  region      = var.region
  subnet_cidr = "10.30.0.0/24"
  # El servicio se expone dentro del cluster (ClusterIP); estas reglas solo
  # aplican a VMs con los tags ssh / app-server, que acá no hay.
  ssh_source_ranges = ["35.235.240.0/20"] # solo IAP
  app_source_ranges = ["10.30.0.0/24"]
}

module "gke" {
  source = "../../modules/gke"

  name          = "${local.nombre}-gke"
  zone          = var.zone
  environment   = "tf"
  network_id    = module.network.network_id
  subnetwork_id = module.network.subnetwork_id

  # 2 nodos e2-standard-2 (2 vCPU, 8 GB): entran 5 réplicas de la API, Postgres,
  # Prometheus y k6. Con el autoscaler puede llegar a 3 si el HPA lo pide.
  machine_type   = var.machine_type
  node_count     = 2
  min_node_count = 2
  max_node_count = 3
  workload_pool  = "${var.project_id}.svc.id.goog"

  depends_on = [google_project_service.apis]
}

# --- Datos y modelos ----------------------------------------------------------

resource "google_storage_bucket" "ventas" {
  name     = "${var.project_id}-${local.nombre}"
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # es un bucket de curso: tofu destroy lo borra con todo

  # Por si un entrenamiento pisa active.json por error: se puede recuperar la versión anterior.
  versioning {
    enabled = true
  }
  lifecycle_rule {
    condition {
      num_newer_versions = 5
    }
    action {
      type = "Delete"
    }
  }

  labels = { proyecto = "tf-ventas", owner = var.sufijo }
}

# Los datos no están en el repo: se suben desde la copia local del repo del Curso 1.
resource "google_storage_bucket_object" "datos" {
  for_each = var.datos_dir == "" ? toset([]) : toset(["Export_seco_anonimizado.xlsx", "productos.xlsx"])

  bucket = google_storage_bucket.ventas.name
  name   = "data/${each.value}"
  source = "${var.datos_dir}/${each.value}"
}

# --- Identidad de los pods (Workload Identity) --------------------------------

resource "google_service_account" "pods" {
  account_id   = local.nombre
  display_name = "Pods del servicio de ventas (API, trainer, corrida mensual)"
}

# Lee datos, lee y escribe modelos. Solo en este bucket.
resource "google_storage_bucket_iam_member" "pods" {
  bucket = google_storage_bucket.ventas.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.pods.email}"
}

resource "google_service_account_iam_member" "ksa" {
  for_each = toset(local.ksas)

  service_account_id = google_service_account.pods.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[${local.namespace}/${each.value}]"

  depends_on = [module.gke] # el pool <proyecto>.svc.id.goog existe recién con el cluster
}

# --- GitHub Actions por OIDC ----------------------------------------------------

# El provider del lab 4 solo confía en el repo clase4-prueba-oidc (attribute_condition).
# Este confía solo en el repo del trabajo final.
resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = var.github_pool_id
  workload_identity_pool_provider_id = "github-tf-${var.sufijo}"
  display_name                       = "GitHub TF ventas"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  attribute_condition = "assertion.repository == '${var.github_repo}'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

data "google_service_account" "deployer" {
  account_id = var.deployer_service_account
}

resource "google_service_account_iam_member" "deployer_wif" {
  service_account_id = data.google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global/workloadIdentityPools/${var.github_pool_id}/attribute.repository/${var.github_repo}"
}

# El deployer ya publica imágenes (artifactregistry.writer, lab 4). Además:
# desplegar con Helm en el cluster, y leer el bucket para la prueba de humo.
resource "google_project_iam_member" "deployer_gke" {
  project = var.project_id
  role    = "roles/container.developer"
  member  = "serviceAccount:${data.google_service_account.deployer.email}"
}

resource "google_storage_bucket_iam_member" "deployer_lectura" {
  bucket = google_storage_bucket.ventas.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${data.google_service_account.deployer.email}"
}

# --- Presupuesto (opcional) -----------------------------------------------------

resource "google_billing_budget" "ventas" {
  count = var.billing_account == "" ? 0 : 1

  billing_account = var.billing_account
  display_name    = "TF ventas ${var.sufijo}"

  budget_filter {
    projects = ["projects/${data.google_project.this.number}"]
  }

  amount {
    specified_amount {
      currency_code = var.budget_currency
      units         = tostring(var.budget_amount)
    }
  }

  # Avisos por mail a los administradores de la cuenta de facturación.
  dynamic "threshold_rules" {
    for_each = [0.5, 0.9, 1.0]
    content {
      threshold_percent = threshold_rules.value
    }
  }

  depends_on = [google_project_service.apis]
}

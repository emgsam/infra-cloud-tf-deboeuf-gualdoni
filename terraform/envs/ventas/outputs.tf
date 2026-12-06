output "bucket" {
  description = "DATA_URI = gs://<esto>/data y MODELS_URI = gs://<esto>/models"
  value       = google_storage_bucket.ventas.name
}

output "pods_service_account" {
  description = "Va en la anotación iam.gke.io/gcp-service-account de las cuentas de Kubernetes (valor gsa del chart)."
  value       = google_service_account.pods.email
}

output "cluster_name" {
  value = module.gke.cluster_name
}

output "get_credentials" {
  value = "gcloud container clusters get-credentials ${module.gke.cluster_name} --zone ${var.zone} --project ${var.project_id}"
}

output "github_workload_identity_provider" {
  description = "Variable de GitHub GCP_WORKLOAD_IDENTITY_PROVIDER_TF"
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "github_variables" {
  description = "Variables del repo (Settings > Secrets and variables > Actions > Variables)"
  value = {
    VENTAS_PROJECT_ID                 = var.project_id
    GCP_WORKLOAD_IDENTITY_PROVIDER_TF = google_iam_workload_identity_pool_provider.github.name
    GCP_DEPLOY_SERVICE_ACCOUNT        = data.google_service_account.deployer.email
    VENTAS_BUCKET                     = google_storage_bucket.ventas.name
    VENTAS_GSA                        = google_service_account.pods.email
    GKE_CLUSTER                       = module.gke.cluster_name
    GCP_ZONE                          = var.zone
  }
}

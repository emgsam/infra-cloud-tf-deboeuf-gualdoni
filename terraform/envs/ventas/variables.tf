variable "project_id" {
  description = "Proyecto de GCP (unlu-ia-deboeuf). Sin default: nunca se escribe en el código."
  type        = string
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "zone" {
  description = "Cluster zonal: un solo plano de control, más barato que uno regional."
  type        = string
  default     = "us-central1-a"
}

variable "sufijo" {
  description = "Sufijo de todos los recursos, para no chocar con los labs del compañero en el mismo proyecto."
  type        = string
  default     = "emi"
}

variable "machine_type" {
  type    = string
  default = "e2-standard-2"
}

variable "datos_dir" {
  description = "Carpeta local con Export_seco_anonimizado.xlsx y productos.xlsx (la carpeta datos/ del repo del Curso 1). Vacío = subirlos a mano con gcloud storage cp."
  type        = string
  default     = ""
}

variable "github_repo" {
  description = "Repo que puede desplegar por OIDC, owner/nombre exacto."
  type        = string
  default     = "emgsam/infra-cloud-tf-deboeuf-gualdoni"
}

variable "github_pool_id" {
  description = "Pool de Workload Identity Federation creado en el lab de la clase 4."
  type        = string
  default     = "github-pool"
}

variable "deployer_service_account" {
  description = "Cuenta que usa GitHub Actions (del lab 4): publica imágenes y despliega."
  type        = string
  default     = "app-deployer"
}

variable "billing_account" {
  description = "ID de la cuenta de facturación (XXXXXX-XXXXXX-XXXXXX) para la alerta de presupuesto. Vacío = sin alerta. Hace falta permiso de billing.costsManager."
  type        = string
  default     = ""
}

variable "budget_amount" {
  type    = number
  default = 20
}

variable "budget_currency" {
  description = "Tiene que ser la moneda de la cuenta de facturación."
  type        = string
  default     = "USD"
}

# Estado remoto en el bucket del lab 2, con su propio prefijo:
#   tofu init -backend-config="bucket=<PROJECT_ID>-tfstate"
terraform {
  backend "gcs" {
    prefix = "tf-ventas-emi"
  }
}

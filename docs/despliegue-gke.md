# Despliegue en GKE y pruebas de carga · Accesorios que faltan

Pasos para levantar el servicio en Google Cloud, medirlo y bajarlo. Se corre desde WSL con
`gcloud` logueado como dueño del proyecto (`unlu-ia-deboeuf`). Todo lo que se crea lleva el sufijo
`-emi` para no chocar con los labs de Walter en el mismo proyecto.

**Costo aproximado mientras existe:** 2 nodos `e2-standard-2` (unos USD 0,13 por hora) más el disco
de Postgres. El plano de control de un cluster zonal entra en el crédito gratis de GKE. Al terminar,
`tofu destroy` (paso 6).

## 0. Herramientas

```bash
gcloud components install gke-gcloud-auth-plugin kubectl   # o: sudo apt install google-cloud-cli-gke-gcloud-auth-plugin kubectl
tofu version && helm version
```

## 1. Infraestructura con Terraform (una vez)

```bash
cd terraform/envs/ventas
cp ventas.tfvars.example ventas.tfvars
# editar ventas.tfvars: datos_dir = la carpeta datos/ de tu copia del repo del Curso 1
tofu init -backend-config="bucket=unlu-ia-deboeuf-tfstate"
tofu apply -var-file=ventas.tfvars          # unos 10 minutos (el cluster es lo que más tarda)
tofu output github_variables
```

Crea la red `ventas-emi-vpc`, el cluster `ventas-emi-gke` con Workload Identity, el bucket
`unlu-ia-deboeuf-ventas-emi` (sube los dos Excel a `data/`), la cuenta `ventas-emi` que usan los
pods, y un provider de OIDC (`github-tf-emi`) que confía solo en este repo. A la cuenta
`app-deployer` del lab 4 le agrega `container.developer` para que GitHub Actions pueda desplegar.

La alerta de presupuesto es opcional: poner `billing_account` en `ventas.tfvars`
(`gcloud billing accounts list`). Necesita permiso sobre la cuenta de facturación.

## 2. Variables de GitHub

En **Settings > Secrets and variables > Actions > Variables**, una por cada valor de
`tofu output github_variables`: `VENTAS_PROJECT_ID`, `GCP_WORKLOAD_IDENTITY_PROVIDER_TF`,
`GCP_DEPLOY_SERVICE_ACCOUNT`, `VENTAS_BUCKET`, `VENTAS_GSA`, `GKE_CLUSTER`, `GCP_ZONE`.
No hay secrets: GitHub entra por OIDC.

## 3. Prometheus y Grafana (opcional, para el tablero y las alertas)

```bash
gcloud container clusters get-credentials ventas-emi-gke --zone us-central1-a --project unlu-ia-deboeuf
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm upgrade --install kube-prom prometheus-community/kube-prometheus-stack --version 91.9.0 \
  -n observability --create-namespace -f observability/kube-prometheus-stack-values.yaml --wait
```

Después, agregar la variable `VENTAS_MONITORING=true`: el próximo despliegue crea el
ServiceMonitor, las cuatro alertas (`VentasLatenciaAlta`, `VentasErrores`,
`VentasVersionesDistintas`, `VentasDescartesBase`) y el tablero "Accesorios que faltan".

```bash
kubectl -n observability port-forward svc/kube-prom-grafana 3000:80        # http://localhost:3000
kubectl -n observability port-forward svc/kube-prom-kube-prometheus-prometheus 9090  # /alerts
```

## 4. Desplegar

**Actions > ventas > Run workflow** (o un push a `main` que toque `ventas-ia/`). El workflow:

1. corre los tests;
2. construye `ventas-api` y `ventas-trainer` y los sube a Artifact Registry con el SHA;
3. hace `helm upgrade --install ventas` en el namespace `ventas`;
4. si es la primera vez (no hay `models/active.json`), corre el entrenamiento como Job (unos 3 minutos);
5. espera a la API y hace una prueba de humo de `/healthz` y `/predict`.

Opciones al correrlo a mano: reentrenar, correr la puntuación de cierre de mes, réplicas fijas o HPA.
Quedan dos CronJobs: `ventas-trainer` (día 2 de cada mes, 6:00) y `ventas-puntuar` (8:00).

Para probar la API desde la PC:

```bash
kubectl -n ventas port-forward svc/ventas-api 8000:8000     # http://localhost:8000/docs
```

## 5. Pruebas de carga

### Las 12 corridas (réplicas fijas)

Con el HPA apagado (el default):

```bash
./loadtest/ventas-matriz.sh             # 1, 3, 5 réplicas x 1, 2, 5, 10 usuarios, 60 s cada una
```

Cada corrida es un Job de k6 dentro del cluster que le pega al Service `ventas-api`. El
resultado queda en `loadtest/resultados/<fecha>.csv`: pedidos por segundo, p50, p95, p99 y errores.
Va a la tabla de pruebas de carga del informe.

Qué esperar: cada pod atiende las predicciones de a una (ver `api.py`), así que una réplica da
unos 18 pedidos por segundo en una laptop, sin importar cuántos usuarios haya. Con más usuarios
que réplicas, la latencia crece y la capacidad no. Con más réplicas que usuarios, sobran réplicas.

### El HPA con la carga real

```bash
helm upgrade ventas helm/charts/ventas -n ventas --reuse-values \
  --set api.autoscaling.enabled=true --set scoring.repeticiones=5
kubectl -n ventas create job puntuar-hpa --from=cronjob/ventas-puntuar
kubectl -n ventas get hpa ventas-api -w        # en otra terminal: réplicas y CPU
kubectl -n ventas logs -f job/puntuar-hpa      # una línea por vuelta: pedidos/s, p50, p95
```

La corrida de cierre de mes manda las ~700 compras del último mes, de a 16 en paralelo, cinco
veces seguidas. El HPA sube réplicas cuando la CPU pasa el 60 % de lo pedido, y las baja dos
minutos después de que termina.

## 6. Bajar todo

```bash
helm -n ventas uninstall ventas
kubectl delete namespace ventas                 # borra también el disco de Postgres
cd terraform/envs/ventas && tofu destroy -var-file=ventas.tfvars
```

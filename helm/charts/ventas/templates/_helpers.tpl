{{- define "ventas.image" -}}
{{- $root := index . 0 -}}{{- $name := index . 1 -}}
{{- if $root.Values.image.registry -}}
{{ $root.Values.image.registry }}/{{ $name }}:{{ $root.Values.image.tag }}
{{- else -}}
{{ $name }}:{{ $root.Values.image.tag }}
{{- end -}}
{{- end -}}

{{- define "ventas.labels" -}}
app.kubernetes.io/part-of: ventas
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{/* Dónde están los datos y los modelos: el bucket en GKE, una carpeta en k3d. */}}
{{- define "ventas.dataUri" -}}
{{- if .Values.bucket -}}gs://{{ .Values.bucket }}/data{{- else -}}/datos{{- end -}}
{{- end -}}
{{- define "ventas.modelsUri" -}}
{{- if .Values.bucket -}}gs://{{ .Values.bucket }}/models{{- else -}}/modelos{{- end -}}
{{- end -}}

{{- define "ventas.dbEnv" -}}
{{- if .Values.postgres.enabled }}
- name: POSTGRES_PASSWORD
  valueFrom:
    secretKeyRef:
      name: ventas-postgres
      key: password
- name: DATABASE_URL
  value: postgresql://ventas:$(POSTGRES_PASSWORD)@ventas-postgres:5432/ventas
{{- end }}
{{- end -}}

{{/* Volúmenes locales cuando no hay bucket (k3d). */}}
{{- define "ventas.localMounts" -}}
{{- if not .Values.bucket }}
- name: datos
  mountPath: /datos
  readOnly: true
- name: modelos
  mountPath: /modelos
{{- end }}
{{- end -}}
{{- define "ventas.localVolumes" -}}
{{- if not .Values.bucket }}
- name: datos
  hostPath:
    path: {{ .Values.local.datosPath }}
    type: DirectoryOrCreate
- name: modelos
  hostPath:
    path: {{ .Values.local.modelosPath }}
    type: DirectoryOrCreate
{{- end }}
{{- end -}}

{{- define "ventas.podSecurity" -}}
securityContext:
  runAsNonRoot: true
  runAsUser: 10001
  fsGroup: 10001
{{- end -}}

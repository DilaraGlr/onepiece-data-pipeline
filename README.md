# One Piece Data Pipeline

Pipeline de données serverless automatisé sur Google Cloud Platform : scraping web (1172 chapitres One Piece), OCR Google Vision (20 941 pages), analyse NLP Claude AI (289 mentions), orchestration Cloud Workflows, transformations Dataform, dashboard Streamlit. Infrastructure as Code complète avec Terraform, CI/CD Cloud Build, monitoring avancé et sécurité IAM au moindre privilège.

## Architecture

```mermaid
graph TB
    Scheduler[Cloud Scheduler<br/>Hebdo lundi 9h UTC] --> Workflow[Cloud Workflows]
    Workflow --> Scraper[Job: Scraper<br/>BeautifulSoup]
    Workflow --> OCR[Job: OCR<br/>Vision API]
    Workflow --> NLP[Job: NLP<br/>Claude AI]

    Scraper & OCR & NLP --> BQ[(BigQuery<br/>chapters/dialogues/speakers)]
    OCR --> GCS[(Cloud Storage<br/>Images)]
    NLP --> SM[Secret Manager]

    BQ --> Dataform[Dataform SQL] --> Analytics[(chapter_stats<br/>luffy_stats)]
    Analytics --> Dashboard[Dashboard<br/>Streamlit]

    BQ & GCS & SM -.-> Audit[Audit Logs<br/>→ BigQuery 90 j]
    Scraper & OCR & NLP -.-> Monitoring[Monitoring<br/>4 alertes]
    Budget[Budget Alert] --> Killer[Function<br/>Budget Killer]

    GitHub[Git Push] --> Build[Cloud Build] --> Registry[Artifact Registry] --> Scraper & OCR & NLP & Dashboard
```

## Chiffres clés

| Métrique | Valeur |
|----------|--------|
| **Chapitres scrapés** | 1 172 |
| **Pages OCR extraites** | 20 941 |
| **Mentions analysées** (NLP) | 289 |
| **Service accounts IAM** | 9 (moindre privilège) |
| **Coût mensuel** | < 2 € (hors API Claude) |

## Choix d'ingénierie

- **Idempotence** : Ingestion incrémentale (requête `MAX(chapter_number)` avant scraping), filtrage des pages déjà traitées, chargement par table de staging + `MERGE` avec déduplication (`QUALIFY ROW_NUMBER()`), statut `success_empty` pour arrêt propre sans doublons
- **Résilience** : Retry avec backoff exponentiel (3 tentatives, attentes de 5 s puis 10 s), dead-letter table `failed_pages` pour erreurs item-level sans bloquer le pipeline
- **Performance BigQuery** : Table `dialogues` partitionnée (DAY sur `processed_at`) + clusterisée (`chapter_number`) → -57 % de données scannées sur une requête filtrée (mesuré)
- **Qualité des données** : Assertions Dataform (`uniqueKey`, `nonNull`) sur tables analytiques, échec automatique si doublons ou valeurs nulles
- **Sécurité IAM** : 9 service accounts scopés (écriture BigQuery scopée au dataset, Secret Manager scopé au secret, aucun `roles/owner` ou `roles/editor`), rôle IAM custom créé
- **Observabilité** : Audit Logs → BigQuery (rétention 90 j), 4 alertes Cloud Monitoring (échecs de jobs, indisponibilité du dashboard, escalade IAM, fraîcheur des données), uptime check authentifié (OIDC via l'agent de service Cloud Monitoring) sur le dashboard privé, 4 log-based metrics, 2 dashboards
- **Protection coûts** : budget avec alertes à 50/90/100 % défini dans Terraform, désactivé par défaut (`enable_budget = false`, il faut des droits sur le compte de facturation ; sinon il se crée dans la console de facturation, voir étapes manuelles). Les alertes sont publiées sur Pub/Sub et, à 100 %, la Cloud Function Budget Killer détache la facturation du projet. Lifecycle rules GCS (Nearline 30 j → Coldline 90 j)
- **CI/CD** : Build parallèle de 3 images Docker, tagging par commit Git (`${SHORT_SHA}`), déploiement automatique Terraform sur push `main`

<details>
<summary><strong>Stack technique complète</strong></summary>

| Catégorie | Technologies |
|-----------|-------------|
| **Cloud** | Google Cloud Platform |
| **Compute** | Cloud Run (Jobs + Service), Cloud Functions Gen2 |
| **Orchestration** | Cloud Workflows, Cloud Scheduler |
| **Data** | BigQuery, Dataform, Cloud Storage |
| **AI/ML** | Claude AI (Anthropic), Google Cloud Vision API |
| **IaC** | Terraform 1.6 (backend GCS) |
| **CI/CD** | Cloud Build, Artifact Registry |
| **Security** | Secret Manager, Audit Logs |
| **Monitoring** | Cloud Monitoring, Cloud Logging |
| **Dashboard** | Streamlit, Plotly |
| **Code** | Python 3.11 (Cloud Function : 3.12), SQL, YAML, HCL |

</details>

<details>
<summary><strong>9 Service Accounts IAM (principe du moindre privilège)</strong></summary>

| Service Account | Rôles | Scope |
|----------------|-------|-------|
| `sa-scheduler` | `workflows.invoker` | Projet |
| `sa-workflow` | `run.invoker`, `run.viewer`, `logging.logWriter`, `storage.objectViewer` | Projet + bucket scopé |
| `sa-job-scraper` | `bigquery.dataEditor`, `bigquery.jobUser`, `storage.objectAdmin` | **Dataset onepiece** + bucket scopé |
| `sa-job-ocr` | `bigquery.dataEditor`, `bigquery.jobUser`, `storage.objectAdmin` | **Dataset onepiece** + bucket scopé |
| `sa-job-nlp` | `bigquery.dataEditor`, `bigquery.jobUser`, `secretmanager.secretAccessor` | **Dataset onepiece** + **secret anthropic-api-key uniquement** |
| `sa-dashboard` | `bigquery.dataViewer`, `bigquery.jobUser` | Projet (lecture seule) |
| `sa-dataform` | `bigquery.dataEditor`, `bigquery.jobUser` | Datasets onepiece + dataform_assertions (+ variantes `_dev`) |
| `sa-budget-killer` | `billing.projectManager` | Projet |
| `sa-cloudbuild` | 15 rôles projet, dont 1 rôle custom (artifactregistry, run, workflows...) + admin par service account | Projet (déploiement IaC) |

- Aucun service account avec `roles/owner` ou `roles/editor`
- IAM BigQuery en écriture scopé au dataset (pas tous les datasets) ; seul le dashboard a un accès en lecture au niveau projet
- IAM Secret Manager scopé au secret (NLP accède uniquement à Anthropic, pas Gemini)
- Rôle IAM custom `secretmanager_metadata_manager` créé

</details>

<details>
<summary><strong>Fonctionnement du pipeline</strong></summary>

### 1. Cloud Scheduler → Cloud Workflows
Déclenchement hebdomadaire (lundi 9h UTC) via API REST OAuth2

### 2. Workflow : Orchestration séquentielle
- **Scraper** : Lance job → poll statut 30s → lit `_status/scraper-status.json` → valide (`success`/`error`/`success_empty`)
- **OCR** : Si nouveaux chapitres → lance job → poll → validation
- **NLP** : Si nouvelles pages OCR → lance job → poll → validation

### 3. Scraper (BeautifulSoup)
```
1. Requête BigQuery : MAX(chapter_number) → dernier chapitre traité
2. Scrape le site source (variable `SOURCE_URL`) → liste tous chapitres disponibles
3. Filtre : nouveaux chapitres uniquement (ingestion incrémentale)
4. Écrit BigQuery : table chapters
5. Écrit GCS : _status/scraper-status.json
```

### 4. OCR (Google Cloud Vision API)
```
1. Requête BigQuery : chapitres déjà traités
2. Pour chaque nouvelle page :
   - Télécharge image
   - Upload GCS : chapitre-X/page-YYY.jpg
   - Vision API (avec retry : 3 tentatives, attentes 5 s puis 10 s)
   - Écrit BigQuery : table dialogues (partitionnée DAY + clusterisée)
3. Erreurs → table failed_pages (dead-letter)
```

### 5. NLP (Claude AI Haiku)
```
1. Requête BigQuery : pages contenant "roi des pirates"
2. Pour chaque page non analysée :
   - Prompt Claude (40 lignes) : contexte One Piece, classification
   - Parse JSON : speaker, phrase, luffy_says_it, about_luffy
   - Écrit BigQuery : table speakers
3. Erreurs → table failed_pages
```

### 6. Dataform : Transformations SQL
- **chapter_stats** : Statistiques par chapitre, arcs narratifs, moyenne mobile centrée (±25 chapitres), top 10 des chapitres les plus longs
- **luffy_stats** : Agrégations mentions Luffy (par lui-même vs. sur lui)
- **Assertions** : `uniqueKey`, `nonNull` → échec si doublons

### 7. Dashboard Streamlit
Cloud Run Service (autoscaling 0-10), visualisations Plotly, accès IAM restreint

</details>

<details>
<summary><strong>Structure du repo</strong></summary>

```
onepiece-data-pipeline/
├── terraform/               # Infrastructure as Code
│   ├── main.tf             # BigQuery, GCS, Cloud Run, secrets
│   ├── service_accounts.tf # 9 service accounts + IAM
│   ├── workflows.tf        # Cloud Workflows orchestration
│   ├── dataform.tf         # Dataform repository
│   ├── audit.tf            # Audit logs → BigQuery
│   ├── monitoring.tf       # Alertes + dashboards
│   ├── budget.tf           # Budget (désactivable) + topic Pub/Sub + Cloud Function killer
│   ├── cloudbuild.tf       # Trigger CI/CD
│   └── backend.tf          # State backend GCS
│
├── scraper/                # Code Python
│   ├── scraper.py          # BeautifulSoup scraping
│   ├── ocr_pipeline.py     # Google Vision API
│   ├── nlp_pipeline.py     # Claude AI (Anthropic)
│   ├── dashboard.py        # Streamlit + Plotly
│   ├── utils.py            # Retry backoff exponentiel
│   ├── workflow.yaml       # Définition Cloud Workflows
│   ├── Dockerfile          # Image scraper + OCR
│   ├── Dockerfile.dashboard
│   └── Dockerfile.nlp
│
├── dataform/               # Transformations SQL
│   ├── definitions/
│   │   ├── chapter_stats.sqlx
│   │   ├── luffy_stats.sqlx
│   │   └── sources/
│   └── workflow_settings.yaml
│
├── functions/
│   └── kill-billing/       # Budget Killer (détache billing à 100%)
│       ├── main.py
│       └── requirements.txt
│
├── queries/
│   └── echecs_par_semaine.sql  # Analyse logs erreurs
│
└── cloudbuild.yaml         # CI/CD : build + deploy auto
```

</details>

<details>
<summary><strong>Déploiement</strong></summary>

### Prérequis
- GCP project + Billing Account
- `gcloud`, `terraform` >= 1.6

### 1. Configuration Terraform
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
cp backend.hcl.example backend.hcl
# Éditer terraform.tfvars : project_id, region, images_bucket_name, tf_state_bucket, source_url, billing_account_id
# Éditer backend.hcl : bucket du state Terraform
# Ces deux fichiers sont ignorés par git
```

### 2. Déployer l'infrastructure
```bash
# Créer le bucket Terraform state (1ère fois uniquement)
gsutil mb -l europe-west1 gs://<TFSTATE_BUCKET>

terraform init -backend-config=backend.hcl
terraform plan -var="image_tag=latest"
terraform apply -var="image_tag=latest"
```

### 3. Ajouter la valeur du secret API
Le secret `anthropic-api-key` est créé (vide) par `terraform apply` ; il reste à y ajouter la clé :
```bash
echo -n "sk-ant-..." | gcloud secrets versions add anthropic-api-key --data-file=-
```

### 4. Build et push des images
Le CI/CD Cloud Build se déclenche automatiquement sur push `main`.

Pour build manuel :
```bash
docker build -f scraper/Dockerfile -t europe-west1-docker.pkg.dev/<PROJECT_ID>/onepiece-repo/scraper:latest scraper/
docker push europe-west1-docker.pkg.dev/<PROJECT_ID>/onepiece-repo/scraper:latest
# Idem pour dashboard et nlp-pipeline
```

### 5. Étapes manuelles (hors Terraform)
- **Trigger Cloud Build** : la connexion GitHub App n'est pas gérable par Terraform. Créer le trigger dans la console Cloud Build (nom `onepiece-deploy-main`, région `europe-west1`, push sur `^main$`, fichier `cloudbuild.yaml`), puis l'importer si besoin avec `terraform import google_cloudbuild_trigger.onepiece_deploy <ID>`. Ses substitutions (`_BILLING_ACCOUNT_ID`, `_TF_STATE_BUCKET`, `_IMAGES_BUCKET`, `_SOURCE_URL`) sont ensuite gérées par Terraform à partir de `terraform.tfvars`.
- **Nouveau service account** : `sa-cloudbuild` n'a pas `iam.serviceAccounts.create`. Avant un `apply` qui crée un SA, accorder ponctuellement `roles/iam.serviceAccountCreator` à `sa-cloudbuild` (`gcloud projects add-iam-policy-binding <PROJECT_ID> --member=serviceAccount:sa-cloudbuild@<PROJECT_ID>.iam.gserviceaccount.com --role=roles/iam.serviceAccountCreator --condition=None`), puis le révoquer juste après.
- **Budget et alertes 50/90/100 %** : le budget se crée dans la console de facturation, car il faut des droits sur le compte de facturation (la ressource `google_billing_budget` de `budget.tf` est désactivée par défaut, `enable_budget = false`). Le créer dans Billing > Budgets & alerts avec des seuils à 50, 90 et 100 %, et le relier au topic Pub/Sub `budget-alerts` pour déclencher la Cloud Function budget-killer.
- **Export de facturation BigQuery** : après `terraform apply` (qui crée le dataset `billing_export`), l'activer dans la console Billing > Billing export > BigQuery export > Detailed usage cost, avec le dataset `billing_export`. Les premières données arrivent sous ~24 h. Le script `terraform/enable_billing_export.sh` affiche ces étapes.

### 6. Test manuel du pipeline
```bash
gcloud workflows run onepiece-workflow --location=europe-west1
```

</details>

---

**Auteur** : [DilaraGlr](https://github.com/DilaraGlr)

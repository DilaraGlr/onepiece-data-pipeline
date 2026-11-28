import json
import os
import sys
import tempfile
import time
from datetime import datetime, timezone

import anthropic
from google.cloud import bigquery, secretmanager, storage

from utils import retry_with_backoff

# ============================================================
# CONFIGURATION
# ============================================================

PROJECT_ID = "YOUR_PROJECT_ID"
DIALOGUES_TABLE = "YOUR_PROJECT_ID.onepiece.dialogues"
SPEAKERS_TABLE = "YOUR_PROJECT_ID.onepiece.speakers"
SPEAKERS_STAGING_TABLE = "YOUR_PROJECT_ID.onepiece.speakers_staging"
FAILED_PAGES_TABLE = "YOUR_PROJECT_ID.onepiece.failed_pages"
SECRET_NAME = (
    "projects/YOUR_PROJECT_ID/secrets/anthropic-api-key/versions/latest"
)


# ============================================================
# ÉTAPE 0 — Récupérer la clé API depuis Secret Manager
# ============================================================

def get_anthropic_api_key():
    client = secretmanager.SecretManagerServiceClient()
    response = client.access_secret_version(name=SECRET_NAME)
    return response.payload.data.decode("utf-8")


# ============================================================
# ÉTAPE 1 — Créer la table speakers si elle n'existe pas
# ============================================================

def create_speakers_table_if_not_exists(client):
    schema = [
        bigquery.SchemaField("chapter_number", "INTEGER"),
        bigquery.SchemaField("page_number", "INTEGER"),
        bigquery.SchemaField("speaker", "STRING"),
        bigquery.SchemaField("phrase", "STRING"),
        bigquery.SchemaField("luffy_says_it", "BOOLEAN"),
        bigquery.SchemaField("about_luffy", "BOOLEAN"),
    ]
    table = bigquery.Table(SPEAKERS_TABLE, schema=schema)
    client.create_table(table, exists_ok=True)
    print("✅ Table speakers prête")


def create_speakers_staging_table_if_not_exists(client):
    """Crée la staging table speakers_staging si elle n'existe pas."""
    schema = [
        bigquery.SchemaField("chapter_number", "INTEGER", mode="REQUIRED"),
        bigquery.SchemaField("page_number", "INTEGER", mode="REQUIRED"),
        bigquery.SchemaField("speaker", "STRING", mode="REQUIRED"),
        bigquery.SchemaField("phrase", "STRING", mode="REQUIRED"),
        bigquery.SchemaField("luffy_says_it", "BOOLEAN", mode="REQUIRED"),
        bigquery.SchemaField("about_luffy", "BOOLEAN", mode="REQUIRED"),
    ]

    table = bigquery.Table(SPEAKERS_STAGING_TABLE, schema=schema)

    try:
        client.get_table(SPEAKERS_STAGING_TABLE)
    except Exception:
        client.create_table(table)
        print(f"✅ Table staging {SPEAKERS_STAGING_TABLE} créée")


def load_speakers_via_merge(client, rows):
    """Charge les speakers via staging table + MERGE pour éviter doublons."""
    print(f"  📦 Chargement de {len(rows)} lignes via staging + MERGE...")

    # Étape 1 : Charger dans staging (TRUNCATE pour vider avant)
    job_config = bigquery.LoadJobConfig(
        write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
        source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
    )
    job = client.load_table_from_json(rows, SPEAKERS_STAGING_TABLE, job_config=job_config)
    job.result()
    print(f"  ✅ Staging table chargée ({len(rows)} lignes)")

    # Étape 2 : MERGE dédupliqué vers table finale
    merge_query = f"""
    MERGE `{SPEAKERS_TABLE}` T
    USING (
      SELECT *
      FROM `{SPEAKERS_STAGING_TABLE}`
      WHERE TRUE
      QUALIFY ROW_NUMBER() OVER (
        PARTITION BY chapter_number, page_number, speaker, phrase
        ORDER BY chapter_number
      ) = 1
    ) S
    ON T.chapter_number = S.chapter_number
       AND T.page_number = S.page_number
       AND T.speaker = S.speaker
       AND T.phrase = S.phrase
    WHEN NOT MATCHED THEN
      INSERT (chapter_number, page_number, speaker, phrase, luffy_says_it, about_luffy)
      VALUES (S.chapter_number, S.page_number, S.speaker, S.phrase, S.luffy_says_it, S.about_luffy)
    """
    merge_job = client.query(merge_query)
    merge_job.result()

    stats = merge_job._properties.get('statistics', {}).get('query', {}).get('dmlStats', {})
    inserted = stats.get('insertedRowCount', 0)
    print(f"  ✅ MERGE terminé : {inserted} nouvelles mentions insérées")


# ============================================================
# ÉTAPE 2 — Récupérer les pages déjà traitées
# ============================================================

def get_processed_pages(client):
    try:
        query = f"""
            SELECT DISTINCT chapter_number, page_number
            FROM `{SPEAKERS_TABLE}`
        """
        result = client.query(query).result()
        return {(row.chapter_number, row.page_number) for row in result}
    except Exception:
        return set()


# ============================================================
# ÉTAPE 3 — Récupérer les pages avec "roi des pirates"
# ============================================================

def get_relevant_pages(client):
    query = f"""
        SELECT chapter_number, page_number, extracted_text
        FROM `{DIALOGUES_TABLE}`
        WHERE LOWER(REGEXP_REPLACE(extracted_text, r'\\s+', ' '))
              LIKE '%roi des pirates%'
        ORDER BY chapter_number, page_number
    """
    result = client.query(query).result()
    return [
        (row.chapter_number, row.page_number, row.extracted_text)
        for row in result
    ]


# ============================================================
# ÉTAPE 4 — Analyser une page avec Claude Haiku
# ============================================================

def analyze_page_with_claude(anthropic_client, text, chapter, page):
    prompt = f"""Tu es un expert du manga One Piece en français.
Voici le texte extrait par OCR d'une page du manga
(chapitre {chapter}, page {page}).

CONTEXTE IMPORTANT :
- Luffy peut être désigné par : "Luffy", "L", "Lu", "Monkey",
  "Monkey D. Luffy", "le capitaine", "chapeau de paille",
  ou simplement par "je/moi" dans un dialogue
- Le texte OCR est souvent fragmenté — les bulles sont
  séparées par des sauts de ligne
- "luffy_says_it" = true si Luffy exprime lui-même
  sa volonté de devenir roi des pirates
  (phrases comme : "je serai", "je vais devenir",
  "ce sera moi", "je deviendrai", "mon rêve")
- "about_luffy" = true si quelqu'un d'autre mentionne
  Luffy comme futur roi, ou si c'est un texte narratif
  décrivant l'objectif de Luffy

TEXTE:
{text}

Trouve TOUTES les occurrences où "roi des pirates"
est mentionné dans ce texte.

Réponds UNIQUEMENT en JSON sans markdown :
{{
  "mentions": [
    {{
      "speaker": "Luffy ou nom du personnage ou narrateur",
      "phrase": "phrase exacte contenant roi des pirates",
      "luffy_says_it": true ou false,
      "about_luffy": true ou false
    }}
  ]
}}

- luffy_says_it = true si Luffy affirme qu'il sera roi des pirates
- about_luffy = true si quelqu'un d'autre parle de Luffy comme roi

Si aucune mention claire : {{"mentions": []}}"""

    def _call_claude_api():
        response = anthropic_client.messages.create(
            model="claude-haiku-4-5-20251001",
            max_tokens=1000,
            messages=[{"role": "user", "content": prompt}],
        )
        return response

    # Appel avec retry
    response = retry_with_backoff(
        _call_claude_api,
        max_retries=3,
        operation_name="Claude API"
    )

    raw = response.content[0].text.strip()

    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        clean = raw.replace("```json", "").replace("```", "").strip()
        return json.loads(clean)


# ============================================================
# ÉCRIRE LE STATUT DU JOB DANS GCS
# ============================================================

def write_status_to_gcs(status, records_processed, records_failed, error_message=None):
    """Écrit un fichier status.json dans GCS pour le workflow."""
    bucket_name = "YOUR_IMAGES_BUCKET"
    status_data = {
        "status": status,
        "records_processed": records_processed,
        "records_failed": records_failed,
        "error_message": error_message,
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }

    try:
        storage_client = storage.Client(project=PROJECT_ID)
        bucket = storage_client.bucket(bucket_name)
        blob = bucket.blob("_status/nlp-status.json")
        blob.upload_from_string(
            json.dumps(status_data, indent=2),
            content_type="application/json",
        )
        print(f"✅ Statut écrit dans gs://{bucket_name}/_status/nlp-status.json")
    except Exception as e:
        print(f"⚠️  Impossible d'écrire le statut dans GCS : {e}")


# ============================================================
# PROGRAMME PRINCIPAL
# ============================================================

def main():
    print("=" * 50)
    print("🧠  One Piece — NLP Pipeline (Claude Haiku)")
    print("=" * 50)

    records_processed = 0
    records_failed = 0
    error_message = None
    failed_pages_records = []  # Dead-letter table pour erreurs item-level

    try:
        api_key = get_anthropic_api_key()
        anthropic_client = anthropic.Anthropic(api_key=api_key)
        bq_client = bigquery.Client(project=PROJECT_ID)

        create_speakers_table_if_not_exists(bq_client)
        create_speakers_staging_table_if_not_exists(bq_client)

        processed = get_processed_pages(bq_client)
        pages = get_relevant_pages(bq_client)

        to_process = [
            (ch, pg, txt) for ch, pg, txt in pages
            if (ch, pg) not in processed
        ]

        if not to_process:
            print("\n📚 Aucune nouvelle page à analyser")
            write_status_to_gcs("success_empty", 0, 0)
            return

        print(f"\n📚 {len(to_process)} pages à analyser")

        rows = []
        for chapter_number, page_number, text in to_process:
            print(f"  🧠 Chapitre {chapter_number} page {page_number}...")

            try:
                result = analyze_page_with_claude(
                    anthropic_client, text, chapter_number, page_number
                )

                for mention in result.get("mentions", []):
                    rows.append({
                        "chapter_number": chapter_number,
                        "page_number": page_number,
                        "speaker": mention.get("speaker", "inconnu"),
                        "phrase": mention.get("phrase", ""),
                        "luffy_says_it": mention.get("luffy_says_it", False),
                        "about_luffy": mention.get("about_luffy", False),
                    })

            except Exception as e:
                print(f"  ⚠️ Erreur page {page_number} : {e}")
                records_failed += 1
                # Enregistrer l'erreur Claude API ou JSON parse
                error_type = "json_parse_error" if "JSON" in str(e) or "json" in str(e).lower() else "claude_api_error"
                failed_pages_records.append({
                    "chapter_number": chapter_number,
                    "page_number": page_number,
                    "pipeline_step": "nlp",
                    "error_type": error_type,
                    "error_message": str(e),
                    "source_url": None,  # Pas de GCS path disponible dans NLP
                    "failed_at": datetime.now(timezone.utc).isoformat(),
                })

            time.sleep(0.3)

        # Charger toutes les lignes via staging + MERGE (évite les doublons)
        if rows:
            load_speakers_via_merge(bq_client, rows)
            records_processed = len(rows)

        # Insérer toutes les erreurs dans la dead-letter table
        if failed_pages_records:
            print(f"\n📝 Enregistrement de {len(failed_pages_records)} échecs dans failed_pages...")
            try:
                job_config = bigquery.LoadJobConfig(
                    write_disposition=bigquery.WriteDisposition.WRITE_APPEND,
                    source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
                )
                job = bq_client.load_table_from_json(
                    failed_pages_records,
                    FAILED_PAGES_TABLE,
                    job_config=job_config,
                )
                job.result()
                print(f"  ✅ {len(failed_pages_records)} échecs enregistrés")
            except Exception as e:
                print(f"  ⚠️ Erreur lors de l'écriture dans failed_pages : {e}")

        print(f"\n🏴‍☠️  NLP Pipeline terminé ! ({records_processed} pages traitées, {records_failed} échecs)")
        write_status_to_gcs("success", records_processed, records_failed)

    except Exception as e:
        error_message = f"Erreur critique NLP : {str(e)}"
        print(f"\n❌ {error_message}")
        write_status_to_gcs("error", records_processed, records_failed, error_message)
        sys.exit(1)


if __name__ == "__main__":
    main()
import json
import os
import sys
from datetime import datetime, timezone
from urllib.parse import urlparse

from google.cloud import bigquery, storage

PROJECT_ID = os.environ["PROJECT_ID"]
BUCKET_NAME = os.environ["BUCKET_NAME"]
SOURCE_NAME = urlparse(os.environ["SOURCE_URL"]).netloc
DATASET_ID = "onepiece"
TABLE_ID = "chapters"

TABLE_REF = f"{PROJECT_ID}.{DATASET_ID}.{TABLE_ID}"
STAGING_TABLE_REF = f"{PROJECT_ID}.{DATASET_ID}.{TABLE_ID}_staging"


def load_json(filepath):
    print(f"\nLecture du fichier {filepath}...")

    with open(filepath, "r", encoding="utf-8") as f:
        data = json.load(f)

    chapters = data.get("chapters", [])
    print(f"{len(chapters)} chapitres trouvés dans le fichier")
    return chapters


def format_chapter(chapter):
    return {
        "chapter_number": chapter.get("chapter_number"),
        "url": chapter.get("url"),
        "image_count": chapter.get("image_count", 0),
        "source": SOURCE_NAME,
        "language": "fr",
        "scraped_at": chapter.get("scraped_at"),
    }


def create_staging_table_if_not_exists(client):
    schema = [
        bigquery.SchemaField("scraped_at", "TIMESTAMP"),
        bigquery.SchemaField("chapter_number", "INTEGER"),
        bigquery.SchemaField("source", "STRING"),
        bigquery.SchemaField("language", "STRING"),
        bigquery.SchemaField("url", "STRING"),
        bigquery.SchemaField("image_count", "INTEGER"),
    ]

    table = bigquery.Table(STAGING_TABLE_REF, schema=schema)
    table = client.create_table(table, exists_ok=True)
    print(f"Staging table {STAGING_TABLE_REF} prête")


def load_to_bigquery(chapters):
    print(f"\nConnexion à BigQuery ({TABLE_REF})...")

    client = bigquery.Client(project=PROJECT_ID)

    create_staging_table_if_not_exists(client)

    rows = [format_chapter(chap) for chap in chapters]

    print(f"Chargement de {len(rows)} chapitres dans staging table...")

    job_config = bigquery.LoadJobConfig(
        write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
        source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
    )

    job = client.load_table_from_json(
        rows,
        STAGING_TABLE_REF,
        job_config=job_config,
    )

    job.result()
    print(f"Staging table chargée")

    print(f"MERGE vers {TABLE_REF} (dédoublonnage sur chapter_number)...")

    merge_query = f"""
    MERGE `{TABLE_REF}` T
    USING (
      SELECT *
      FROM `{STAGING_TABLE_REF}`
      WHERE TRUE
      QUALIFY ROW_NUMBER() OVER (PARTITION BY chapter_number ORDER BY scraped_at DESC) = 1
    ) S
    ON T.chapter_number = S.chapter_number
    WHEN MATCHED THEN
      UPDATE SET
        url = S.url,
        image_count = S.image_count,
        source = S.source,
        language = S.language,
        scraped_at = S.scraped_at
    WHEN NOT MATCHED THEN
      INSERT (chapter_number, url, image_count, source, language, scraped_at)
      VALUES (S.chapter_number, S.url, S.image_count, S.source, S.language, S.scraped_at)
    """

    merge_job = client.query(merge_query)
    merge_job.result()

    stats = merge_job._properties.get('statistics', {}).get('query', {}).get('dmlStats', {})
    inserted = stats.get('insertedRowCount', 0)
    updated = stats.get('updatedRowCount', 0)

    print(f"MERGE terminé : {inserted} insérés, {updated} mis à jour")
    return len(rows)


def write_status_to_gcs(status, records_processed, records_failed, error_message=None):
    bucket_name = BUCKET_NAME
    status_path = "_status/scraper-status.json"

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
        blob = bucket.blob(status_path)
        blob.upload_from_string(
            json.dumps(status_data, indent=2),
            content_type="application/json",
        )
        print(f"Statut écrit dans gs://{bucket_name}/{status_path}")
    except Exception as e:
        print(f"Impossible d'écrire le statut dans GCS : {e}")


def main():
    print("=" * 50)
    print("One Piece — Chargement vers BigQuery")
    print("=" * 50)

    records_processed = 0
    records_failed = 0
    error_message = None

    try:
        if not os.path.exists("output.json"):
            print("Aucun nouveau chapitre à charger (output.json absent)")
            write_status_to_gcs("success_empty", 0, 0)
            return

        chapters = load_json("output.json")

        if not chapters:
            print("output.json contient 0 chapitres, rien à charger")
            write_status_to_gcs("success_empty", 0, 0)
            return

        records_processed = load_to_bigquery(chapters)

        print("\nChargement terminé !")
        write_status_to_gcs("success", records_processed, records_failed)

    except Exception as e:
        error_message = f"Erreur critique lors du chargement BigQuery : {str(e)}"
        print(f"\n{error_message}")
        write_status_to_gcs("error", records_processed, records_failed, error_message)
        sys.exit(1)


if __name__ == "__main__":
    main()

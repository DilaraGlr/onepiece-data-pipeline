WITH logs_recents AS (
  SELECT
    timestamp,
    severity,
    resource.labels.job_name AS job_name,
    textPayload,
    jsonPayload
  FROM
    `YOUR_PROJECT_ID.pipeline_logs.cloud_run_job_*`
  WHERE
    timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 3 MONTH)
    AND severity >= 'ERROR'
    AND resource.labels.job_name IN (
      'onepiece-scraper-job',
      'ocr-pipeline-job',
      'nlp-pipeline-job'
    )
)

SELECT
  TIMESTAMP_TRUNC(timestamp, WEEK(MONDAY)) AS semaine,

  job_name,

  COUNT(*) AS nombre_erreurs,

  COUNTIF(severity = 'ERROR') AS erreurs,
  COUNTIF(severity = 'CRITICAL') AS critical,
  COUNTIF(severity IN ('ALERT', 'EMERGENCY')) AS alert_emergency,

  MIN(timestamp) AS premier_echec,
  MAX(timestamp) AS dernier_echec

FROM
  logs_recents

GROUP BY
  semaine,
  job_name

ORDER BY
  semaine DESC,
  nombre_erreurs DESC,
  job_name

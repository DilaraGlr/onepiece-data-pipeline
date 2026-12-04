import json
import os
import time
from datetime import datetime, timezone
from urllib.parse import urlparse

import requests
from bs4 import BeautifulSoup
from google.cloud import bigquery


BASE_URL = os.environ["SOURCE_URL"].rstrip("/")
SOURCE_NAME = urlparse(BASE_URL).netloc
MANGA_URL = f"{BASE_URL}/manga/one-piece/"
PROJECT_ID = os.environ["PROJECT_ID"]
TABLE_REF = f"{PROJECT_ID}.onepiece.chapters"

HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) "
        "Chrome/120.0.0.0 Safari/537.36"
    ),
    "Referer": BASE_URL,
}


def request_with_retry(url, max_retries=3):
    for attempt in range(max_retries):
        try:
            response = requests.get(
                url,
                headers=HEADERS,
                timeout=30,
            )
            if response.status_code == 200:
                return response

            print(
                f"  Statut {response.status_code} "
                f"pour {url}"
            )

        except requests.exceptions.RequestException as e:
            print(f"  Erreur réseau : {e}")

        if attempt < max_retries - 1:
            wait = 5 * (2 ** attempt)
            print(
                f"  Tentative {attempt + 1}/{max_retries}"
                f" échouée, retry dans {wait}s..."
            )
            time.sleep(wait)

    print(f"  Échec après {max_retries} tentatives : {url}")
    return None


def get_last_chapter_from_bq():
    print("\nVérification du dernier chapitre dans BigQuery...")

    client = bigquery.Client(project=PROJECT_ID)

    query = f"""
        SELECT MAX(chapter_number) as last_chapter
        FROM `{TABLE_REF}`
    """
    result = client.query(query).result()
    row = list(result)[0]
    last = row.last_chapter if row.last_chapter else 0

    print(f"Dernier chapitre connu : #{last}")

    query_freshness = f"""
        SELECT chapter_number, scraped_at
        FROM `{TABLE_REF}`
        ORDER BY chapter_number DESC
        LIMIT 1
    """
    result_freshness = client.query(query_freshness).result()
    freshness_row = list(result_freshness)[0] if result_freshness.total_rows > 0 else None

    if freshness_row and freshness_row.scraped_at:
        days_since_last = (datetime.now(timezone.utc) - freshness_row.scraped_at).days
        if days_since_last > 21:
            print(json.dumps({
                "severity": "WARNING",
                "event": "data_freshness_stale",
                "last_chapter_number": freshness_row.chapter_number,
                "last_scraped_at": freshness_row.scraped_at.isoformat()
            }))
            print(f"ATTENTION : Dernier chapitre ({freshness_row.chapter_number}) ingéré il y a {days_since_last} jours")

    return int(last)


def get_chapter_list():
    print("\nRécupération de la liste des chapitres...")

    response = request_with_retry(MANGA_URL)

    if not response:
        print("Impossible d'accéder au site source")
        return []

    soup = BeautifulSoup(response.text, "html.parser")

    chapters = []
    for a in soup.find_all("a", href=True):
        href = a["href"]
        if "chapitre" in href.lower() and "vf" in href.lower():
            parts = href.split("chapitre-")
            if len(parts) > 1:
                num = parts[1].split("-vf")[0]
                try:
                    float(num)
                    chapters.append({
                        "number": num,
                        "url": href,
                    })
                except ValueError:
                    pass

    seen = set()
    unique = []
    for chap in chapters:
        if chap["number"] not in seen:
            seen.add(chap["number"])
            unique.append(chap)

    unique.sort(key=lambda x: float(x["number"]))

    print(f"{len(unique)} chapitres trouvés sur le site")
    return unique


def get_chapter_images(chapter_url):
    response = request_with_retry(chapter_url)

    if not response:
        return []

    soup = BeautifulSoup(response.text, "html.parser")

    images = []
    for img in soup.find_all("img", attrs={"data-src": True}):
        src = img["data-src"]
        if "scans" in src or "jpg" in src or "png" in src:
            images.append(src)

    return images


def main():
    print("=" * 50)
    print("One Piece — Scraper")
    print("=" * 50)

    limit = int(os.getenv("CHAPTER_LIMIT", "0"))

    if limit > 0:
        last_chapter = 0
        print(f"\nMode test : {limit} premiers chapitres")
    else:
        last_chapter = get_last_chapter_from_bq()

    all_chapters = get_chapter_list()

    if not all_chapters:
        print("Aucun chapitre trouvé.")
        return

    if limit > 0:
        chapters_to_scrape = all_chapters[:limit]
    else:
        chapters_to_scrape = [
            c for c in all_chapters
            if int(float(c["number"])) > last_chapter
        ]

    if not chapters_to_scrape:
        print("\nAucun nouveau chapitre à scraper !")
        output = {
            "manga": "One Piece",
            "source": SOURCE_NAME,
            "language": "fr",
            "total_chapters_available": len(all_chapters),
            "scraped_at": datetime.now(timezone.utc).isoformat(),
            "chapters": [],
        }
        with open("output.json", "w", encoding="utf-8") as f:
            json.dump(output, f, ensure_ascii=False, indent=2)
        print("output.json écrit avec 0 chapitres (évite la relecture d'un vieux fichier)")
        return

    print(
        f"\n{len(chapters_to_scrape)} nouveaux chapitres "
        f"à scraper..."
    )

    results = []
    for chap in chapters_to_scrape:
        print(f"  Chapitre {chap['number']}...")
        images = get_chapter_images(chap["url"])

        results.append({
            "chapter_number": chap["number"],
            "url": chap["url"],
            "image_count": len(images),
            "image_urls": images,
            "scraped_at": datetime.now(timezone.utc).isoformat(),
        })

        print(f"     {len(images)} images trouvées")
        time.sleep(1)

    output = {
        "manga": "One Piece",
        "source": SOURCE_NAME,
        "language": "fr",
        "total_chapters_available": len(all_chapters),
        "scraped_at": datetime.now(timezone.utc).isoformat(),
        "chapters": results,
    }

    with open("output.json", "w", encoding="utf-8") as f:
        json.dump(output, f, ensure_ascii=False, indent=2)

    print("\nDonnées sauvegardées dans output.json")
    print(f"Scraping terminé ! ({len(results)} chapitres)")


if __name__ == "__main__":
    main()

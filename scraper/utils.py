import time


def retry_with_backoff(func, *args, max_retries=3, operation_name="opération", **kwargs):
    for attempt in range(max_retries):
        try:
            return func(*args, **kwargs)
        except Exception as e:
            error_msg = str(e)

            if any(keyword in error_msg.lower() for keyword in [
                "authentication", "unauthorized", "forbidden",
                "invalid", "not found", "400", "401", "403", "404"
            ]):
                print(f"  Erreur définitive ({operation_name}) : {error_msg}")
                raise

            if attempt == max_retries - 1:
                print(f"  Échec après {max_retries} tentatives ({operation_name}) : {error_msg}")
                raise

            wait = 5 * (2 ** attempt)
            print(
                f"  Tentative {attempt + 1}/{max_retries} échouée "
                f"({operation_name}), retry dans {wait}s... ({error_msg})"
            )
            time.sleep(wait)

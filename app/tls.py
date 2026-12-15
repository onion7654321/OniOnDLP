"""Verified HTTPS connections for source and frozen builds."""
import ssl

import certifi


def https_context() -> ssl.SSLContext:
    context = ssl.create_default_context()
    context.load_verify_locations(cafile=certifi.where())
    return context

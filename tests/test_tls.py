import ssl
import unittest

from app.tls import https_context


class TLSContextTests(unittest.TestCase):
    def test_verified_context_has_trusted_certificates(self):
        context = https_context()
        self.assertEqual(context.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(context.check_hostname)
        self.assertGreater(context.cert_store_stats()["x509_ca"], 0)

"""Tests of make_staging_realm.py (standard library only, like the script).

python -m unittest discover -s infra/keycloak -p "test_*.py"
"""

import copy
import json
import unittest

import make_staging_realm as gen


def source_realm() -> dict:
    return json.loads(gen.SOURCE.read_text(encoding="utf-8"))


class StagingRealmTest(unittest.TestCase):
    def test_mail_flows_are_off_without_smtp(self) -> None:
        staging = gen.make_staging(source_realm())

        self.assertNotIn("smtpServer", staging)
        self.assertFalse(staging["registrationAllowed"])
        self.assertFalse(staging["verifyEmail"])
        self.assertFalse(staging["resetPasswordAllowed"])

    def test_local_realm_keeps_its_settings(self) -> None:
        realm = source_realm()
        before = copy.deepcopy(realm)

        gen.make_staging(realm)

        self.assertEqual(realm, before)
        self.assertTrue(realm["registrationAllowed"])

    def test_brute_force_protection_is_required(self) -> None:
        staging = gen.make_staging(source_realm())
        self.assertTrue(staging["bruteForceProtected"])

        realm = source_realm()
        realm["bruteForceProtected"] = False
        with self.assertRaises(SystemExit):
            gen.make_staging(realm)

    def test_demo_users_are_verified(self) -> None:
        staging = gen.make_staging(source_realm())
        demo = [u for u in staging["users"] if "serviceAccountClientId" not in u]

        self.assertEqual(len(demo), len(gen.DEMO_USERS))
        self.assertTrue(all(u["emailVerified"] for u in demo))

    def test_committed_staging_realm_is_up_to_date(self) -> None:
        self.assertEqual(gen.TARGET.read_text(encoding="utf-8"), gen.render())


if __name__ == "__main__":
    unittest.main()

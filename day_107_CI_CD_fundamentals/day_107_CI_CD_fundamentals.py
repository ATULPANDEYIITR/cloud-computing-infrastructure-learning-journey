#!/usr/bin/env python3
"""
CI/CD Fundamentals Simulator
Demonstrates continuous integration, builds, automated testing,
artifact creation, deployment, and pipeline status tracking.
"""

import argparse
import hashlib
import json
import logging
import sys
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path


logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(message)s",
    datefmt="%H:%M:%S"
)

logger = logging.getLogger("cicd")


class PipelineError(Exception):
    """Raised when a pipeline stage fails."""


class CICDPipeline:

    VALID_ENVIRONMENTS = {"development", "staging", "production"}

    def __init__(self, environment="staging", fail_tests=False):
        if environment not in self.VALID_ENVIRONMENTS:
            raise ValueError("Invalid deployment environment.")

        self.pipeline_id = str(uuid.uuid4())
        self.environment = environment
        self.fail_tests = fail_tests
        self.status = "PENDING"
        self.stages = []
        self.artifact = None

    def record_stage(self, name, status, message):
        self.stages.append({
            "name": name,
            "status": status,
            "message": message,
            "timestamp": datetime.now(timezone.utc).isoformat()
        })

        logger.info("%s: %s - %s", name, status, message)

    def build(self):
        try:
            source = {
                "application": "demo-application",
                "version": "1.0.0",
                "environment": self.environment
            }

            content = json.dumps(source, sort_keys=True).encode("utf-8")
            checksum = hashlib.sha256(content).hexdigest()

            self.artifact = {
                "name": "application-1.0.0.json",
                "checksum": checksum,
                "content": source
            }

            self.record_stage(
                "BUILD",
                "SUCCESS",
                f"Artifact created. SHA256: {checksum}"
            )

        except Exception as exc:
            self.record_stage("BUILD", "FAILED", str(exc))
            raise PipelineError("Build failed.") from exc

    def test(self):
        if self.artifact is None:
            raise PipelineError("Testing requires a successful build.")

        tests = {
            "unit_test": True,
            "integration_test": True,
            "security_check": True,
            "configuration_check": True
        }

        if self.fail_tests:
            tests["unit_test"] = False

        passed = sum(tests.values())
        total = len(tests)

        if passed != total:
            self.record_stage(
                "TEST",
                "FAILED",
                f"{passed}/{total} checks passed."
            )
            raise PipelineError("Automated tests failed.")

        self.record_stage(
            "TEST",
            "SUCCESS",
            f"All {total} automated checks passed."
        )

    def package(self):
        if self.artifact is None:
            raise PipelineError("Packaging requires a build.")

        self.artifact["package_status"] = "READY"

        self.record_stage(
            "PACKAGE",
            "SUCCESS",
            "Application artifact packaged successfully."
        )

    def deploy(self):
        if self.artifact is None:
            raise PipelineError("Deployment requires a valid artifact.")

        if self.artifact.get("package_status") != "READY":
            raise PipelineError("Deployment blocked: artifact not packaged.")

        if self.environment == "production":
            logger.warning("Production deployment selected.")

        self.artifact["deployment"] = {
            "environment": self.environment,
            "status": "DEPLOYED"
        }

        self.record_stage(
            "DEPLOY",
            "SUCCESS",
            f"Application deployed to {self.environment}."
        )

    def run(self):
        self.status = "RUNNING"

        logger.info("Pipeline started: %s", self.pipeline_id)

        try:
            self.build()
            self.test()
            self.package()
            self.deploy()

            self.status = "SUCCESS"

        except PipelineError as exc:
            self.status = "FAILED"
            logger.error("Pipeline stopped: %s", exc)

        finally:
            self.generate_report()

        return self.status

    def generate_report(self):
        report = {
            "pipeline_id": self.pipeline_id,
            "environment": self.environment,
            "status": self.status,
            "stages": self.stages,
            "artifact": self.artifact
        }

        output = Path("cicd_report.json")

        try:
            output.write_text(
                json.dumps(report, indent=4),
                encoding="utf-8"
            )
            logger.info("Pipeline report saved: %s", output.resolve())

        except OSError as exc:
            logger.error("Unable to save report: %s", exc)


def main():
    parser = argparse.ArgumentParser(
        description="CI/CD Pipeline Fundamentals Simulator"
    )

    parser.add_argument(
        "--environment",
        choices=["development", "staging", "production"],
        default="staging"
    )

    parser.add_argument(
        "--fail-tests",
        action="store_true",
        help="Simulate an automated testing failure."
    )

    args = parser.parse_args()

    try:
        pipeline = CICDPipeline(
            environment=args.environment,
            fail_tests=args.fail_tests
        )

        status = pipeline.run()

        print("\n========== PIPELINE SUMMARY ==========")
        print(f"Pipeline ID : {pipeline.pipeline_id}")
        print(f"Environment : {pipeline.environment}")
        print(f"Status      : {status}")
        print(f"Stages      : {len(pipeline.stages)}")
        print("======================================")

        sys.exit(0 if status == "SUCCESS" else 1)

    except (ValueError, OSError) as exc:
        logger.error("Configuration error: %s", exc)
        sys.exit(2)


if __name__ == "__main__":
    main()

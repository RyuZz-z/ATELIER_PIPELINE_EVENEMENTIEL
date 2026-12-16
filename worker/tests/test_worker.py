"""Tests unitaires du worker : AWS est simulé par moto, Floci n'est pas nécessaire."""

import hashlib
from datetime import datetime
import json
import os
import sys

import boto3
import pytest
from moto import mock_aws

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

os.environ.pop("AWS_ENDPOINT_URL", None)
os.environ.update(AWS_ACCESS_KEY_ID="test", AWS_SECRET_ACCESS_KEY="test", AWS_DEFAULT_REGION="us-east-1")

import worker  # noqa: E402


@pytest.fixture
def aws_env():
    with mock_aws():
        s3, sqs = boto3.client("s3"), boto3.client("sqs")
        s3.create_bucket(Bucket="uploads")
        url = sqs.create_queue(QueueName="jobs")["QueueUrl"]
        boto3.client("dynamodb").create_table(
            TableName="results",
            KeySchema=[{"AttributeName": "job_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "job_id", "AttributeType": "S"}],
            BillingMode="PAY_PER_REQUEST",
        )
        table = boto3.resource("dynamodb").Table("results")
        yield s3, sqs, url, table


def send_and_receive(sqs, url, body):
    sqs.send_message(QueueUrl=url, MessageBody=body)
    return sqs.receive_message(QueueUrl=url)["Messages"][0]


def test_compute_stats():
    data = b"un deux trois\nquatre\n"
    assert worker.compute_stats(data) == {
        "lines": 2, "words": 4, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(),
    }


def test_compute_stats_binary_does_not_crash():
    stats = worker.compute_stats(bytes(range(256)))
    assert stats["bytes"] == 256


def test_valid_message_gives_done(aws_env):
    s3, sqs, url, table = aws_env
    s3.put_object(Bucket="uploads", Key="j1/a.txt", Body=b"a b\nc\n")
    msg = send_and_receive(sqs, url, json.dumps({"job_id": "j1", "bucket": "uploads", "key": "j1/a.txt"}))
    worker.handle(msg, sqs, url, s3, table)
    item = table.get_item(Key={"job_id": "j1"})["Item"]
    assert item["status"] == "DONE"
    assert (item["lines"], item["words"], item["bytes"]) == (2, 3, 6)
    assert item["filename"] == "a.txt"
    # le message a été supprimé de la queue
    attrs = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["All"])["Attributes"]
    assert attrs["ApproximateNumberOfMessages"] == "0"
    assert attrs["ApproximateNumberOfMessagesNotVisible"] == "0"


def test_missing_object_gives_failed(aws_env):
    s3, sqs, url, table = aws_env
    msg = send_and_receive(sqs, url, json.dumps({"job_id": "j2", "bucket": "uploads", "key": "j2/absent"}))
    worker.handle(msg, sqs, url, s3, table)
    item = table.get_item(Key={"job_id": "j2"})["Item"]
    assert item["status"] == "FAILED"
    assert "introuvable" in item["error"]


def test_invalid_json_is_retried_not_crashing(aws_env):
    s3, sqs, url, table = aws_env
    msg = send_and_receive(sqs, url, "ceci n'est pas du JSON")
    worker.handle(msg, sqs, url, s3, table)  # ne doit pas lever d'exception
    # visibilité remise à 0 : le message est immédiatement re-livrable (puis DLQ)
    again = sqs.receive_message(QueueUrl=url)["Messages"]
    assert again[0]["Body"] == "ceci n'est pas du JSON"


def test_sigterm_stops_loop():
    worker.running = True
    worker.stop(15, None)
    assert worker.running is False


def queue_is_empty(sqs, url):
    attrs = sqs.get_queue_attributes(QueueUrl=url, AttributeNames=["All"])["Attributes"]
    return attrs["ApproximateNumberOfMessages"] == "0" and attrs["ApproximateNumberOfMessagesNotVisible"] == "0"


def test_missing_object_message_is_deleted(aws_env):
    s3, sqs, url, table = aws_env
    msg = send_and_receive(sqs, url, json.dumps({"job_id": "j3", "bucket": "uploads", "key": "j3/absent"}))
    worker.handle(msg, sqs, url, s3, table)
    assert queue_is_empty(sqs, url)  # erreur définitive : pas de retry inutile


def test_message_without_key_is_retried(aws_env):
    s3, sqs, url, table = aws_env
    msg = send_and_receive(sqs, url, json.dumps({"job_id": "j4"}))
    worker.handle(msg, sqs, url, s3, table)
    assert sqs.receive_message(QueueUrl=url)["Messages"][0]["Body"] == json.dumps({"job_id": "j4"})
    assert "Item" not in table.get_item(Key={"job_id": "j4"})


def test_done_item_keeps_submitted_at_and_sha256(aws_env):
    s3, sqs, url, table = aws_env
    data = bytes(range(256))  # fichier binaire
    s3.put_object(Bucket="uploads", Key="j5/b.bin", Body=data)
    body = {"job_id": "j5", "bucket": "uploads", "key": "j5/b.bin", "submitted_at": "2026-01-01T00:00:00Z"}
    worker.handle(send_and_receive(sqs, url, json.dumps(body)), sqs, url, s3, table)
    item = table.get_item(Key={"job_id": "j5"})["Item"]
    assert item["status"] == "DONE"
    assert item["sha256"] == hashlib.sha256(data).hexdigest()
    assert item["submitted_at"] == "2026-01-01T00:00:00Z"
    assert datetime.fromisoformat(item["processed_at"]).tzinfo is not None


def test_metrics_are_incremented(aws_env):
    s3, sqs, url, table = aws_env
    ok_before = worker.JOBS_PROCESSED._value.get()
    ko_before = worker.JOBS_FAILED._value.get()
    s3.put_object(Bucket="uploads", Key="j6/c.txt", Body=b"x\n")
    worker.handle(send_and_receive(sqs, url, json.dumps({"job_id": "j6", "bucket": "uploads", "key": "j6/c.txt"})),
                  sqs, url, s3, table)
    worker.handle(send_and_receive(sqs, url, "pas du JSON"), sqs, url, s3, table)
    assert worker.JOBS_PROCESSED._value.get() == ok_before + 1
    assert worker.JOBS_FAILED._value.get() == ko_before + 1


def test_filename_from_api_message_is_kept(aws_env):
    s3, sqs, url, table = aws_env
    s3.put_object(Bucket="uploads", Key="j7/rapport_stage.txt", Body=b"x\n")
    body = {"job_id": "j7", "bucket": "uploads", "key": "j7/rapport_stage.txt", "filename": "rapport_stage.txt",
            "submitted_at": "2026-01-01T00:00:00+00:00"}
    worker.handle(send_and_receive(sqs, url, json.dumps(body)), sqs, url, s3, table)
    item = table.get_item(Key={"job_id": "j7"})["Item"]
    assert (item["status"], item["filename"]) == ("DONE", "rapport_stage.txt")

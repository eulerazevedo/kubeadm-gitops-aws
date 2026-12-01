output "control_plane" {
  value = {
    id         = aws_instance.control_plane.id
    private_ip = aws_instance.control_plane.private_ip
    az         = aws_instance.control_plane.availability_zone
  }
}

output "workers" {
  value = [for w in aws_instance.worker : {
    id         = w.id
    private_ip = w.private_ip
    az         = w.availability_zone
  }]
}

output "worker_ids" {
  value = aws_instance.worker[*].id
}

output "ssm_transfer_bucket" {
  value = aws_s3_bucket.ssm_transfer.id
}

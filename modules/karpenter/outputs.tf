output "controller_role_arn" {
  description = "IRSA role for the Karpenter controller. Annotate its ServiceAccount with it."
  value       = aws_iam_role.controller.arn
}

output "node_role_name" {
  description = "Role Karpenter assigns to nodes. Referenced by EC2NodeClass.spec.role."
  value       = aws_iam_role.node.name
}

output "interruption_queue_name" {
  description = "SQS queue name. Passed to the Karpenter chart as settings.interruptionQueue."
  value       = aws_sqs_queue.interruption.name
}

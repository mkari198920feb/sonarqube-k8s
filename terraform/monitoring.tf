#############################################
# Platform alerts (SQL MI). Pod/app-level alerts live in gitops (PrometheusRule) and Container Insights.
#############################################
locals {
  mi_alerts = var.action_group_id == null ? {} : {
    cpu = {
      description = "SQL MI average CPU > 80% for 15 minutes"
      metric      = "avg_cpu_percent"
      operator    = "GreaterThan"
      threshold   = 80
      severity    = 2
    }
    storage = {
      description = "SQL MI storage used > 85% of reserved"
      metric      = "storage_space_used_mb"
      operator    = "GreaterThan"
      threshold   = var.sql_mi.storage_size_in_gb * 1024 * 0.85
      severity    = 1
    }
    io = {
      description = "SQL MI IO requests sustained high (possible GP IOPS ceiling)"
      metric      = "io_requests"
      operator    = "GreaterThan"
      threshold   = 50000
      severity    = 3
    }
  }
}

resource "azurerm_monitor_metric_alert" "sql_mi" {
  for_each            = local.mi_alerts
  name                = "alert-${local.base}-sqlmi-${each.key}"
  resource_group_name = azurerm_resource_group.this.name
  scopes              = [azurerm_mssql_managed_instance.this.id]
  description         = each.value.description
  severity            = each.value.severity
  frequency           = "PT5M"
  window_size         = "PT15M"

  criteria {
    metric_namespace = "Microsoft.Sql/managedInstances"
    metric_name      = each.value.metric
    aggregation      = "Average"
    operator         = each.value.operator
    threshold        = each.value.threshold
  }

  action {
    action_group_id = var.action_group_id
  }

  tags = local.tags
}

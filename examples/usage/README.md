# Example: Lifecycle Target Environment

Dieses Beispiel deployt eine Zielumgebung, um die Lifecycle-Kontrolle des Moduls lifecycle-schedule realistisch zu testen.

## Enthaltene Ressourcen

- Automation Account + Runbook + Policy Set aus dem Modul lifecycle-schedule
- SQL Managed Instance
- PostgreSQL Flexible Server
- MySQL Flexible Server

## Voraussetzungen

- Terraform >= 1.9
- Berechtigungen zum Erstellen von Policy-, RBAC- und Datenbank-Ressourcen in der Zielsubscription

## Deployment

1. Terraform initialisieren

   ```shell
   terraform init
   ```

2. Variablen setzen (mindestens target_subscription_id)

   ```shell
   terraform apply -var="target_subscription_id=<SUBSCRIPTION_UUID>"
   ```

## Aufraeumen

```shell
terraform destroy -var="target_subscription_id=<SUBSCRIPTION_UUID>"
```

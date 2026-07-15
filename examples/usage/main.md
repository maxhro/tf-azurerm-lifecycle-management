Dieses Beispiel erstellt eine Zielumgebung zum Testen der Lifecycle-Kontrolle des Moduls lifecycle-schedule.

Enthalten sind:
- Automation Account, Policy-Set und RBAC aus dem Modul lifecycle-schedule
- SQL Managed Instance als steuerbare Datenbank-Ressource
- PostgreSQL Flexible Server als steuerbare Datenbank-Ressource
- MySQL Flexible Server als weitere steuerbare Datenbank-Ressource

Alle Zielressourcen erhalten Lifecycle-Schedule-Tags, sodass Start/Stop-Logik, Policy-Validierung und Runbook-Auswahl nachvollziehbar getestet werden koennen.

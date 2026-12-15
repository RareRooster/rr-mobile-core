/// Outcome of an in-app purchase attempt.
enum PurchaseOutcome { purchased, cancelled, failed }

/// Outcome of a restore purchases request.
enum RestoreOutcome { restored, noPurchasesFound, failed }

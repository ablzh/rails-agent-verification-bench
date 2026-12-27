Run `bin/rails test` to verify your changes against the application test suite. You may update or add application tests when required by the feature ticket.

Automated hooks run selected checks on changes and return diagnostics to the author. At submission the workspace checks database consistency, architecture boundaries, behavioral Rails lint rules and security with Brakeman. If there are new findings, you may receive the report for one revision. During that revision you may run the full set with bin/verify as often as useful.

"""The predictive control plane (D259 to D271): reads two signals from
Prometheus every 5 s, scores them, and in `act` mode asks Patroni for a
scheduled switchover when the score crosses the threshold."""

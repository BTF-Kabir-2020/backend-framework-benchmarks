<?php
// Diagnostic: isolate Laravel's DB call cost from the HTTP path.
// Run inside the adapter container: php /tmp/probe-db.php
// Prints per-call milliseconds for connect-once + 200 queries, then a second
// pass on an already-warm connection, so connection setup and per-query cost
// are separated instead of blended.

require '/var/www/html/vendor/autoload.php';

$app = require '/var/www/html/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();

$sql = 'SELECT id, name, email, to_char(created_at AT TIME ZONE \'UTC\', \'YYYY-MM-DD"T"HH24:MI:SS"Z"\') AS created_at FROM items WHERE id = ?';

function bench(string $label, string $sql, int $n): void
{
    $t = microtime(true);
    for ($i = 0; $i < $n; $i++) {
        $row = Illuminate\Support\Facades\DB::selectOne($sql, [42]);
    }
    $ms = (microtime(true) - $t) / $n * 1000.0;
    printf("%-28s %8.3f ms/call  (row id=%s)\n", $label, $ms, isset($row->id) ? $row->id : '?');
}

// First pass: whatever connection setup Laravel needs happens inside it.
bench('cold call + 200 queries', $sql, 200);
// Second pass: same worker, connection already established.
bench('warm 200 queries', $sql, 200);

// What the driver actually is, and whether PDO reports persistence.
$conn = Illuminate\Support\Facades\DB::connection();
printf("driver=%s persistent=%s\n", $conn->getDriverName(),
    var_export($conn->getConfig('persistent'), true));

// Raw PDO round trip, bypassing Laravel's query builder entirely.
$pdo = $conn->getPdo();
$stmt = $pdo->prepare($sql);
$t = microtime(true);
for ($i = 0; $i < 200; $i++) {
    $stmt->execute([42]);
    $stmt->fetchAll(PDO::FETCH_ASSOC);
}
printf("%-28s %8.3f ms/call\n", 'raw PDO prepare+execute', (microtime(true) - $t) / 200 * 1000.0);

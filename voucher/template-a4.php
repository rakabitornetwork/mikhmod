<?php
// Satu voucher untuk mode cetak A4 isi 56 (4 kolom x 14 baris, 50 x 20,3 mm).
// Ukuran kisi diatur di print.php (small=a4).
$a4h = function ($s) { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); };
$a4info = implode(' ', array_filter(array($validity, $timelimit, $datalimit), 'strlen'));
$a4same = ($usermode == "vc" || $username === $password);
// kecilkan huruf bila kode panjang supaya tidak terpotong
$a4len = $a4same ? strlen($username) : 6 + max(strlen($username), strlen($password));
$a4size = round(min($a4same ? 14 : 10, 125 / (0.61 * max(1, $a4len))), 1);
?>
<div class="v56">
  <div class="v56-row"><b><?= $a4h($hotspotname); ?></b><span>[<?= $num; ?>]</span></div>
  <div class="v56-code" style="font-size:<?= $a4size; ?>pt">
<?php if ($a4same) { ?>
    <?= $a4h($username); ?>

<?php } else { ?>
    <div>User: <?= $a4h($username); ?></div>
    <div>Pass: <?= $a4h($password); ?></div>
<?php } ?>
  </div>
  <div class="v56-row"><span><?= $a4h($a4info); ?></span><b><?= $a4h($price); ?></b></div>
</div>

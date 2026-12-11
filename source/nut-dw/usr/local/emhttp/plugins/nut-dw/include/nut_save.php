<?
/* Copyright Derek Macias (parts of code from NUT package)
 * Copyright macester (parts of code from NUT package)
 * Copyright gfjardim (parts of code from NUT package)
 * Copyright SimonF (parts of code from NUT package)
 * Copyright Dan Landon (parts of code from Web GUI)
 * Copyright Bergware International (parts of code from Web GUI)
 * Copyright Lime Technology (any and all other parts of Unraid)
 *
 * Copyright desertwitch (as author and maintainer of this file)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License 2
 * as published by the Free Software Foundation.
 *
 * The above copyright notice and this permission notice shall be
 * included in all copies or substantial portions of the Software.
 *
 */
$base     = '/etc/nut/';
$plgpath  = '/boot/config/plugins/nut-dw/ups/';
$editfile = realpath($_POST['editfile'] ?? '');
$plgfile  = $plgpath.basename($editfile);

// only existing files directly inside /etc/nut may be written
if ($editfile && is_file($editfile) && dirname($editfile).'/' === $base && array_key_exists('editdata', $_POST)) {
    // remove carriage returns
    $editdata = str_replace("\r", '', $_POST['editdata']);

    // create directory on flash drive if missing (shouldn't happen)
    if (!is_dir($plgpath)) {
        mkdir($plgpath);
    }

    // one save of a file at a time: both copies are written under the same lock, so two saves cannot leave the
    // flash drive and /etc/nut with different contents. A save waits up to 5 seconds for the one before it.
    $return_var = false;
    $locked = false;
    $lock = fopen('/var/run/nut-dw-save-'.basename($editfile).'.lock', 'ce');
    for ($i = 0; $lock && !($locked = flock($lock, LOCK_EX | LOCK_NB)) && $i < 50; $i++) {
        usleep(100000);
    }
    if ($locked) {
        // save conf file to flash drive regardless of mode (own temp file + rename, so a failed write can't truncate it)
        $tmp = $plgfile.'.'.getmypid().'.tmp';
        $flash_ok = file_put_contents($tmp, $editdata) !== false && rename($tmp, $plgfile);
        if (!$flash_ok) {
            @unlink($tmp);
        }

        // save conf file to local system as well
        $return_var = $flash_ok && file_put_contents($editfile, $editdata, LOCK_EX) !== false;
        flock($lock, LOCK_UN);
    }
    if ($lock) {
        fclose($lock);
    }
} else {
    $return_var = false;
}

if($return_var) {
    $return = ['success' => true, 'saved' => $editfile];
} else {
    $return = ['error' => $editfile];
}

echo json_encode($return);
?>

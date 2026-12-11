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
$base = '/etc/nut/';
$file = realpath($_GET['editfile'] ?? '');
$editfile = false;

// only files directly inside /etc/nut may be opened
if($file && is_file($file) && dirname($file).'/' === $base) {
    $editfile = file_get_contents($file);
}
// an error status, so the editor never takes a message for the contents of a file
if($editfile === false) {
    http_response_code(404);
    $editfile = 'Invalid File';
}
echo json_encode($editfile);
?>

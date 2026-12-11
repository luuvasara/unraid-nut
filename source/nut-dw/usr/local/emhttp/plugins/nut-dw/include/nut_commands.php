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
require_once '/usr/local/emhttp/plugins/nut-dw/include/nut_config.php';
$resp = [];

try {
    // optional nutups: any UPS from nut_ups_list, default the GUI UPS
    $nutups_list = nut_ups_list($nut_name, $nut_ip);
    $nutups = (string)($_POST["nutups"] ?? $nut_name);
    $nutups_target = escapeshellarg($nutups) . "@" . escapeshellarg($nutups_list[$nutups] ?? "");
    $nutups_cmds = isset($nutups_list[$nutups]) ? nut_upscmd_list($nutups_target) : [];

    if(!isset($nutups_list[$nutups])) {
        $resp["error"]["response"] = "Unknown UPS.";
    }
    elseif(($_POST["nutaction"] ?? "") === "outlets") {
        // outlet table for the page: upsc variables plus the commands the UPS lists
        nut_upsc($nutups_target, $nutup_rows, $nutup_unreach);
        $resp["success"]["outlets"] = nut_parse_outlets($nutup_rows, array_keys($nutups_cmds));
    }
    elseif(isset($_POST["nutcmdname"]) && isset($_POST["nutcmduser"]) && isset($_POST["nutcmdpass"]) && !isset($nutups_cmds[$_POST["nutcmdname"]]))
    {
        $resp["error"]["response"] = "Command is not listed by the UPS.";
    }
    elseif(isset($_POST["nutcmdname"]) && isset($_POST["nutcmduser"]) && isset($_POST["nutcmdpass"]))
    {
        $nutcmd = escapeshellarg($_POST["nutcmdname"]);
        $nutcmd_user = escapeshellarg($_POST["nutcmduser"]);
        $nutcmd_pass = escapeshellarg($_POST["nutcmdpass"]);
        $nutcmd_ups = escapeshellarg($nutups);
        $nutcmd_ip = escapeshellarg($nutups_list[$nutups]);
        $nutcmd_arg = (isset($_POST["nutcmdarg"]) && !empty($_POST["nutcmdarg"])) ? escapeshellarg($_POST["nutcmdarg"]) : false;

        // -w: wait for the driver's answer; the whole call runs under a deadline either way (nut_client_set)
        $nutcmd_wait = isset($_POST["nutcmdwait"]) ? "-w " : "";
        [$nutcmd_ok, $nutcmd_text] = nut_client_set("upscmd -u $nutcmd_user -p $nutcmd_pass $nutcmd_wait$nutcmd_ups@$nutcmd_ip $nutcmd" . ($nutcmd_arg ? " $nutcmd_arg" : ""));
        $resp[$nutcmd_ok ? "success" : "error"]["response"] = htmlspecialchars($nutcmd_text);
    } else {
        $resp["error"]["response"] = "Missing required POST variables!";
    }
}
catch (\Throwable $t) {
    error_log($t);
    $resp = [];
    $resp["error"]["response"] = $t->getMessage();
}
catch (\Exception $e) {
    error_log($e);
    $resp = [];
    $resp["error"]["response"] = $e->getMessage();
}

echo(json_encode($resp));
?>

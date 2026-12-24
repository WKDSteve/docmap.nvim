<?php

namespace App\Util;

class Str
{
    public function __construct()
    {
    }

    public static function slug($s)
    {
        return self::upper($s);
    }

    public static function upper($s)
    {
        return pad($s);
    }

    public static function lower($s)
    {
    }

    public static function title($s)
    {
    }
}

function pad($s)
{
    return $s;
}

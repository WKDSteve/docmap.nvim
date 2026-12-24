<?php

function legacy()
{
}

function boot_all()
{
    legacy();
    App\Util\pad('x');
}

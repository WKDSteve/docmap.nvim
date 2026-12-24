<?php

namespace App;

use App\Util\Str;
use App\Util\Str as Text;
use function App\Util\pad;
use Vendor\Http\Client;

class Main extends Base
{
    public function run($x)
    {
        $this->step();
        self::make();
        static::build();
        Str::slug('a');
        Text::upper('a');
        \App\Util\Str::lower('b');
        Util\Str::title('b');
        new Str();
        pad('a');
        helper();
        legacy();
        Client::get('/');
        // Not resolved: a value, the parent, an inherited method, a callable, a name nothing declares.
        $x->step();
        parent::boot();
        $this->boot();
        $x();
        strlen('a');
        new class {
            public function z()
            {
                $this->step();
            }
        };
    }

    public function step()
    {
    }

    public static function make()
    {
        return new self();
    }

    public static function build()
    {
    }

    public function __construct()
    {
    }
}

function helper()
{
}

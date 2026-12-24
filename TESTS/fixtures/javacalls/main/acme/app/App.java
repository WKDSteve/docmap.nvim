package acme.app;

import acme.tools.*;
import acme.util.Strings;
import acme.util.*;
import static acme.util.MathUtil.twice;
import static java.util.Collections.emptyList;

public class App {
    private void helper() {
    }

    public void run(Config cfg) {
        helper();
        Strings.join();
        twice(2);
        Config.load();
        Hammer.hit();
        new Config();
        // Not resolved: a variable's type, an inherited method, a name nothing declares, a name two
        // wildcard imports both offer, and a library.
        cfg.apply();
        super.run();
        unknown();
        Clock.now();
        emptyList();
    }

    public void other() {
        this.helper();
    }

    public void shadow(Object Config) {
        Config.load();
    }

    class Inner {
        void go() {
            helper();
        }
    }

    class Child extends Base {
        void go() {
            helper();
        }
    }
}

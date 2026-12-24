package acme.app

import acme.tools.*
import acme.util.Strings
import acme.util.slug

fun main() {
    helper()
    App().run(Config())
}

fun helper() {
}

class App {
    fun run(cfg: Config) {
        step()
        this.step()
        Config.load()
        Strings.join()
        slug()
        hammer()
        Factory.build()
        shared()
        JUtil.ping()
        // Private to Shared.kt: whatever this is, it is not that one.
        hidden()
        // Not resolved: a value's type, a name nothing declares, a supertype.
        cfg.apply()
        unknown()
        super.hashCode()
    }

    fun step() {
    }

    fun shadow(shared: () -> Unit) {
        shared()
    }

    companion object {
        fun create() {
            setup()
        }

        fun setup() {
        }
    }
}

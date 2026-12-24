package acme.app

import acme.util.{Strings, Text => T}
import acme.tools._

object Main {
  def main(cfg: Config): Unit = {
    helper()
    App.build()
    Config.load()
    Strings.join()
    T.trim()
    Hammer.hit()
    shared()
    // Not resolved: a value's type and a name nothing declares.
    cfg.reload()
    unknown()
  }

  def helper(): Unit = ()
}

class App {
  def run(): Unit = {
    step()
    this.step()
    // The companion's member, which the class does not see without its name.
    setup()
  }

  def step(): Unit = ()
}

object App {
  def build(): Unit = setup()
  def setup(): Unit = ()
}

def top(): Unit = below()

def below(): Unit = ()

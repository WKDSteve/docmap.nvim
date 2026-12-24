import Lib

struct App {
  func run(c: Config) {
    step()
    self.step()
    Self.make()
    inExtension()
    Config.load()
    helper()
    libFunc()
    Tool.go()
    // Not resolved: a value's type, a name nothing declares, another target that is not imported.
    c.apply()
    unknown()
    elsewhere()
  }

  func step() {}
  static func make() {}

  func shadow(helper: () -> Void) {
    helper()
  }
}

func helper() {}

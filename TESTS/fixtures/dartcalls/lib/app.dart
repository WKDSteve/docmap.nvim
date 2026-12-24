import 'package:flutter/material.dart';
import 'src/util.dart' hide hidden;
import 'src/more.dart' as more;
import 'src/shown.dart' show seen;

part 'app.part.dart';

class App extends Base {
  void run(void Function() callback) {
    step();
    this.step();
    App.make();
    App.named();
    Store();
    new Store.empty();
    Store.load();
    helper();
    more.extra();
    seen();
    inPart();
    top();
    // Not resolved: a value, super, a parameter, a local, a hidden or private or unshown name, a package.
    callback();
    var local = 1;
    local.abs();
    items.map((e) => e.step());
    super.step();
    hidden();
    unseen();
    _secret();
    runApp();
  }

  void step() {}

  static App make() => App.named();

  App.named();
}

void top() {
  helper();
}

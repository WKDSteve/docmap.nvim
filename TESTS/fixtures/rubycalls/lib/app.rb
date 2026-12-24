require_relative "helper"
require "json"

module Shop
  class App
    def initialize
      reset
    end

    def run(items, render)
      step
      self.check?
      self.class.build
      App.boot
      Config.load!
      Shop::Config.fetch
      ::Shop::Config.new(1)
      shared
      reopened
      from_helper
      ready == 1
      # Not resolved: a parameter, a local, a value, a block parameter.
      render
      total = 1
      total
      items.step
      items.each { |step| step }
      @x.check?
      puts "done"
    end

    def step; end

    def check?
      true
    end

    def reset
      self.total = 0
    end

    def ready; end

    def total; end

    def render; end

    def self.build
      new
    end

    def self.boot
      build
    end
  end

  class Sub < Base
    def go
      from_helper
    end
  end
end

def shared; end

def script
  shared
  Shop::App.new.run([], nil)
  Shop::App.boot
end

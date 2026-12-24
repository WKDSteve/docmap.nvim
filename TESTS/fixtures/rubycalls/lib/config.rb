module Shop
  class Config
    def initialize(x)
    end

    def self.load!
      fetch
    end

    def self.fetch
    end
  end

  class App
    def reopened; end
  end
end

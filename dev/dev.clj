(ns dev
  (:require [clj-reload.core :as reload]
            [com.brunobonacci.mulog :as u]
            [clj-kondo.core :as clj-kondo]
            [kaocha.repl :as k]
            [clojure.repl :as repl]))

(u/start-publisher! {:type :console-json
                     :pretty? true})

(reload/init
  {:dirs ["src" "dev" "test"]})

(defn reload
  "Reloads and compiles the Clojure namespaces."
  []
  (reload/reload))

(defn lint
  "Lint the entire project (src and test directories)."
  []
  (-> (clj-kondo/run! {:lint ["src" "test" "dev"]})
      (clj-kondo/print!)))

#_(println (repl/doc reload))
#_(println (repl/doc lint))
#_(println (repl/doc k/run))

(ns rwe.main
  (:gen-class)
  (:require [clojure.pprint :as pp]
            [rwe.nlp-logic :as nlp]))

(defn -main [& args]
  (let [sentence (or (first args)
                     "The cat sat on the mat.")
        result (nlp/analyze-text sentence)]
    (pp/pprint result)))

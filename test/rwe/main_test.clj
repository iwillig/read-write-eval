(ns rwe.main-test
  (:require [clojure.test :as t :refer [deftest testing is]]))

(deftest test-okay
  (testing "Given: A valid setup"
    (testing "When: A thing happends"
      (is (true? false) "Then: something fails"))))

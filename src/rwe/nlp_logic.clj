(ns rwe.nlp-logic
  (:require [clojure.core.logic :as logic]
            [opennlp.nlp :as nlp]
            [opennlp.treebank :as tb]
            [opennlp.tools.filters :as filters]))

(def get-sentences (nlp/make-sentence-detector "models/en-sent.bin"))

;; Alias used by rwe.ingest and rwe.markdown
(def split-sentences get-sentences)
(def tokenize (nlp/make-tokenizer "models/en-token.bin"))
(def pos-tag (nlp/make-pos-tagger "models/en-pos-maxent.bin"))
(def chunker (tb/make-treebank-chunker "models/en-chunker.bin"))

(defn extract-noun-phrases [text]
  (let [tokens (tokenize text)
        tagged (pos-tag tokens)
        chunks (chunker tagged)]
    (map #(clojure.string/join " " (:phrase %))
         (filters/noun-phrases chunks))))

(defn extract-verbs [text]
  (let [tokens (tokenize text)
        tagged (pos-tag tokens)]
    (map first (filters/verbs tagged))))

(defn extract-subject-verb-object [text]
  (let [tokens (tokenize text)
        tagged (pos-tag tokens)
        chunks (chunker tagged)
        nps (filters/noun-phrases chunks)
        vps (filters/verb-phrases chunks)]
    {:subject (when (seq nps) (clojure.string/join " " (:phrase (first nps))))
     :verb (when (seq vps) (clojure.string/join " " (:phrase (first vps))))
     :object (when (> (count nps) 1) (clojure.string/join " " (:phrase (second nps))))}))

(defn text->facts [text]
  (let [{:keys [subject verb object]} (extract-subject-verb-object text)
        facts []]
    (cond-> facts
      subject (conj [:subject subject])
      verb (conj [:verb verb])
      object (conj [:object object])
      (and subject verb) (conj [:performs subject verb])
      (and subject verb object) (conj [:acts-on subject verb object]))))

(def knowledge-base
  {:performs [["The cat" "sat"] ["The dog" "runs"]]
   :subjects ["The cat" "The dog" "A user"]
   :verbs ["sat" "runs" "clicks"]
   :objects ["on the mat" "quickly" "the button"]
   :acts-on [["A user" "clicks" "the button"]]
   :requires-action ["clicks"]
   :valid-statements ["The cat sat on the mat."]})

(defn performs [kb actor action]
  (some #{[actor action]} (:performs kb)))

(defn has-subject [kb s]
  ((set (:subjects kb)) s))

(defn has-verb [kb v]
  ((set (:verbs kb)) v))

(defn requires-action [kb action]
  ((set (:requires-action kb)) action))

(defn acts-on [kb actor action target]
  (some #{[actor action target]} (:acts-on kb)))

(defn validate-statement [kb text]
  (let [{:keys [subject verb]} (extract-subject-verb-object text)]
    (if (and subject verb)
      (cond
        (performs kb subject verb) :valid
        (and (has-subject kb subject) (has-verb kb verb)) :structurally-valid
        :else :unrecognized)
      :no-structure)))

(defn find-actions [kb]
  (logic/run* [q]
    (logic/fresh [actor action target]
      (logic/membero [actor action target] (:acts-on kb))
      (logic/membero action (:requires-action kb))
      (logic/== q {:actor actor :action action :target target}))))

(defn analyze-text [text]
  (let [facts (text->facts text)
        validation (validate-statement knowledge-base text)
        actions (find-actions knowledge-base)]
    {:parsed (extract-subject-verb-object text)
     :facts facts
     :validation validation
     :pending-actions actions}))
